// Writes three.json: the linear colors that three.js r188's `WebGPURenderer`
// draws for `scene.backgroundNode` and `scene.environmentNode`, for
// `tests/test_scene_nodes.mojo`. three.js draws them with its WebGL 2 backend
// in headless Chromium, into a float render target with no tone mapping. Run
// it with Playwright and with `THREE` set to the folder that holds the
// `package.json` of three 0.188.0:
//
//   THREE=node_modules/three node three_scene_nodes.mjs > three.json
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
	const TSL = await import( 'three/tsl' );
	const { vec3, float, color, mix, screenUV, normalWorld, normalWorldGeometry, positionWorldDirection, cubeTexture, pmremTexture } = TSL;
	const WIDTH = 8, HEIGHT = 6;

	// Six faces, each of one color.
	const cube = ( colors ) => {

		const faces = colors.map( ( c ) => {

			const data = new Float32Array( 2 * 2 * 4 );
			for ( let i = 0; i < 4; i ++ ) data.set( [ ...c, 1 ], i * 4 );
			const face = new THREE.DataTexture( data, 2, 2, THREE.RGBAFormat, THREE.FloatType );
			face.needsUpdate = true;
			return face;

		} );
		const texture = new THREE.CubeTexture( faces );
		texture.format = THREE.RGBAFormat;
		texture.type = THREE.FloatType;
		texture.colorSpace = THREE.NoColorSpace;
		texture.magFilter = texture.minFilter = THREE.NearestFilter;
		texture.generateMipmaps = false;
		texture.needsUpdate = true;
		return texture;

	};

	const six = cube( [ [ 1, 0, 0 ], [ 0, 1, 1 ], [ 0, 1, 0 ], [ 1, 0, 1 ], [ 0, 0, 1 ], [ 1, 1, 0 ] ] );
	const plain = ( c ) => cube( Array( 6 ).fill( c ) );

	const renderer = new THREE.WebGPURenderer( { forceWebGL: true } );
	await renderer.init();
	const target = new THREE.RenderTarget( WIDTH, HEIGHT, { type: THREE.FloatType } );
	const drawn = async ( scene, camera ) => {

		renderer.setRenderTarget( target );
		renderer.render( scene, camera );
		const pixels = await renderer.readRenderTargetPixelsAsync( target, 0, 0, WIDTH, HEIGHT );
		const colors = [];
		// Rows from the top of the picture.
		for ( let y = HEIGHT - 1; y >= 0; y -- ) for ( let x = 0; x < WIDTH; x ++ ) for ( let k = 0; k < 4; k ++ )
			colors.push( Number( pixels[ ( y * WIDTH + x ) * 4 + k ].toPrecision( 6 ) ) );
		return colors;

	};

	const perspective = new THREE.PerspectiveCamera( 60, WIDTH / HEIGHT, 0.1, 100 );
	perspective.position.set( 3, 1, 2 );
	perspective.lookAt( - 1, 2, - 4 );

	const backgrounds = {};
	const nodes = {
		normal: () => normalWorld.mul( 0.5 ).add( 0.5 ),
		geometry: () => normalWorldGeometry.mul( 0.5 ).add( 0.5 ),
		direction: () => positionWorldDirection.mul( 0.5 ).add( 0.5 ),
		screen: () => vec3( screenUV, 0.25 ),
		turned: () => cubeTexture( six ),
		told: () => cubeTexture( six, positionWorldDirection ),
	};
	for ( const name in nodes ) {

		const scene = new THREE.Scene();
		scene.background = new THREE.Color( 1, 0, 0 );
		scene.backgroundNode = nodes[ name ]();
		scene.backgroundIntensity = 0.5;
		scene.backgroundRotation.set( 0.3, 1.2, 0.4 );
		backgrounds[ name ] = await drawn( scene, perspective );

	}

	const environments = {};
	const lights = {
		color: () => vec3( 0.2, 0.5, 0.8 ),
		mixed: () => mix( pmremTexture( plain( [ 0.2, 0.5, 0.8 ] ) ), pmremTexture( plain( [ 1, 0.1, 0 ] ) ), float( 0.25 ) ),
	};
	for ( const name in lights ) for ( const [ roughness, metalness ] of [ [ 0.5, 0 ], [ 0.3, 1 ] ] ) {

		const scene = new THREE.Scene();
		scene.environment = plain( [ 9, 9, 9 ] );
		scene.environmentNode = lights[ name ]();
		scene.environmentIntensity = 0.5;
		const mesh = new THREE.Mesh( new THREE.PlaneGeometry( 50, 50 ), new THREE.MeshStandardMaterial( { color: new THREE.Color( 0.6, 0.4, 0.2 ), roughness, metalness } ) );
		scene.add( mesh );
		const camera = new THREE.OrthographicCamera( - 4, 4, 3, - 3, 0.1, 100 );
		camera.position.set( 0, 0, 5 );
		const colors = await drawn( scene, camera );
		const at = ( 3 * WIDTH + 4 ) * 4;
		environments[ `${name} ${roughness} ${metalness}` ] = colors.slice( at, at + 3 );

	}

	return { width: WIDTH, height: HEIGHT, backgrounds, environments };

} );
await browser.close();
console.log( JSON.stringify( { three: version, ...result } ) );
