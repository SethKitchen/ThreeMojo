// Writes three.json: what three.js r188's `LightMapper` bakes with its
// `lights` option, for `tests/test_light_mapper.mojo`. three.js draws it with
// the WebGL 2 backend of `WebGPURenderer` in headless Chromium. Run it with
// Playwright and with `THREE` set to the folder that holds the
// `package.json` of three 0.188.0:
//
//   THREE=node_modules/three node three_light_mapper.mjs > three.json
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';

const root = resolve( process.env.THREE ?? 'node_modules/three' );
const { version } = JSON.parse( readFileSync( join( root, 'package.json' ) ) );
if ( version !== '0.188.0' ) throw Error( `Expected three 0.188.0; got ${version}` );

const { chromium } = createRequire( import.meta.url )( 'playwright' );
const browser = await chromium.launch( { args: [ '--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader' ] } );
const page = await browser.newPage();
page.on( 'console', ( m ) => console.error( m.text() ) );
page.on( 'pageerror', ( e ) => console.error( String( e ) ) );
await page.route( 'http://three.test/**', ( route ) => {

	const path = new URL( route.request().url() ).pathname;
	if ( path === '/' ) return route.fulfill( { contentType: 'text/html', body:
		'<script type="importmap">{"imports":{"three":"/build/three.webgpu.js","three/webgpu":"/build/three.webgpu.js","three/tsl":"/build/three.tsl.js","three/addons/":"/examples/jsm/"}}</script>' } );
	return route.fulfill( { contentType: 'text/javascript', body: readFileSync( join( root, path ) ) } );

} );
await page.goto( 'http://three.test/' );

const result = await page.evaluate( async () => {

	const THREE = await import( 'three/webgpu' );
	const { vec3 } = await import( 'three/tsl' );
	const { LightMapper } = await import( 'three/addons/lighting/LightMapper.js' );
	const SIZE = 8;
	const renderer = new THREE.WebGPURenderer( { forceWebGL: true } );
	await renderer.init();
	renderer.shadowMap.enabled = true;
	renderer.shadowMap.type = THREE.BasicShadowMap;

	// A floor of four meters that faces up, and a plate one meter above it.
	const scene = new THREE.Scene();
	const material = new THREE.MeshLambertNodeMaterial( { side: THREE.DoubleSide } );
	const plane = ( size ) => {

		const geometry = new THREE.PlaneGeometry( size, size ).rotateX( - Math.PI / 2 );
		geometry.setAttribute( 'uv1', geometry.attributes.uv );
		return geometry;

	};

	const floor = new THREE.Mesh( plane( 4 ), material );
	floor.receiveShadow = true;
	const plate = new THREE.Mesh( plane( 1 ), material );
	plate.position.y = 1;
	plate.castShadow = true;
	scene.add( floor, plate );

	const sun = new THREE.DirectionalLight( new THREE.Color( 1, 1, 0 ), 3 );
	sun.position.set( 1, 2, 0.5 );
	sun.castShadow = true;
	sun.shadow.mapSize.set( 64, 64 );
	Object.assign( sun.shadow.camera, { left: - 4, right: 4, top: 4, bottom: - 4, near: 0.1, far: 10 } );
	const bulb = new THREE.PointLight( new THREE.Color( 0, 1, 1 ), 5, 6 );
	bulb.position.set( - 1, 1.5, 1 );
	const spot = new THREE.SpotLight( new THREE.Color( 1, 0, 1 ), 20, 0, 0.5, 0.3 );
	spot.position.set( 1, 3, - 1 );
	spot.target.position.set( 0.5, 0, - 0.5 );
	const sky = new THREE.HemisphereLight( new THREE.Color( 0, 1, 1 ), new THREE.Color( 1, 0, 0 ), 0.5 );
	scene.add( sun, sun.target, bulb, spot, spot.target, sky );

	const camera = new THREE.PerspectiveCamera( 50, 1, 0.1, 20 );
	camera.position.set( 0, 6, 6 );
	camera.lookAt( 0, 0, 0 );
	renderer.render( scene, camera );
	renderer.shadowMap.autoUpdate = false;
	sun.shadow.autoUpdate = false;

	const bake = async ( lights, receives, side ) => {

		floor.receiveShadow = receives;
		material.side = side;
		const mapper = new LightMapper( renderer, SIZE, () => vec3( 0.125, 0.25, 0.5 ), { lights } );
		mapper.addObjects( [ floor ] );
		mapper.update( 2 );
		const held = await renderer.readRenderTargetPixelsAsync( mapper._accumulation, 0, 0, SIZE, SIZE );
		// The WebGL 2 backend adds half floats, so a number is good to a thousandth.
		const data = held instanceof Uint16Array ? Array.from( held, THREE.DataUtils.fromHalfFloat ) : held;
		const colors = [];
		for ( let at = 0; at < SIZE * SIZE; at ++ ) for ( let k = 0; k < 3; k ++ ) colors.push( Number( ( data[ at * 4 + k ] / data[ at * 4 + 3 ] ).toPrecision( 5 ) ) );
		return colors;

	};

	return {
		size: SIZE,
		sun: await bake( [ sun ], true, THREE.FrontSide ),
		no_shadow: await bake( [ sun ], false, THREE.FrontSide ),
		all: await bake( [ sun, bulb, spot, sky ], true, THREE.FrontSide ),
		back: await bake( [ sun, sky ], true, THREE.BackSide ),
	};

} );
await browser.close();
console.log( JSON.stringify( { three: version, ...result } ) );
