// Writes three.json: the linear colors that three.js r188's `Water` draws for
// a given reflection and given waves, for `tests/test_reflector.mojo`. three.js draws them with WebGL 2 in headless
// Chromium, into a float render target with no tone mapping. Run it with
// Playwright and with `THREE` set to the folder that holds the
// `package.json` of three 0.188.0:
//
//   THREE=node_modules/three node three_water.mjs > three.json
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
		'<script type="importmap">{"imports":{"three":"/build/three.module.js","three/addons/":"/examples/jsm/"}}</script>' } );
	return route.fulfill( { contentType: 'text/javascript', body: readFileSync( join( root, path ) ) } );

} );
await page.goto( 'http://three.test/' );

const result = await page.evaluate( async () => {

	const THREE = await import( 'three' );
	const { Water } = await import( 'three/addons/objects/Water.js' );
	const SIZE = 16;
	const map = ( texel ) => {

		const data = new Float32Array( 4 * 4 * 4 );
		for ( let i = 0; i < 16; i ++ ) data.set( texel( i ), i * 4 );
		const texture = new THREE.DataTexture( data, 4, 4, THREE.RGBAFormat, THREE.FloatType );
		texture.wrapS = texture.wrapT = THREE.RepeatWrapping;
		texture.magFilter = texture.minFilter = THREE.LinearFilter;
		texture.needsUpdate = true;
		return texture;

	};

	const renderer = new THREE.WebGLRenderer();
	const target = new THREE.WebGLRenderTarget( SIZE, SIZE, { type: THREE.FloatType } );
	const waves = map( ( i ) => [ 0.5 + 0.2 * Math.sin( i * 1.7 ), 0.5 + 0.2 * Math.cos( i * 2.3 ), 0.9, 1 ] );
	const picture = map( ( i ) => [ i / 16, ( i % 4 ) / 4, 1 - i / 16, 1 ] );
	const cases = [];
	for ( const eye of [ [ 0, 2.5, 4 ], [ 3, 0.6, - 2 ] ] ) {

		const water = new Water( new THREE.PlaneGeometry( 6, 6 ), { waterNormals: waves, waterColor: 0x204060, sunColor: 0xffc080, distortionScale: 3.7 } );
		water.onBeforeRender = () => {};
		water.rotation.x = - Math.PI / 2;
		const uniforms = water.material.uniforms;
		uniforms.mirrorSampler.value = picture;
		uniforms.size.value = 50;
		uniforms.time.value = 1.5;
		uniforms.eye.value.fromArray( eye );
		const scene = new THREE.Scene();
		scene.add( water );
		const camera = new THREE.PerspectiveCamera( 40, 1, 0.1, 100 );
		camera.position.fromArray( eye );
		camera.lookAt( 0, 0, 0 );
		camera.updateMatrixWorld();
		uniforms.textureMatrix.value.set( 0.5, 0, 0, 0.5, 0, 0.5, 0, 0.5, 0, 0, 0.5, 0.5, 0, 0, 0, 1 )
			.multiply( camera.projectionMatrix ).multiply( camera.matrixWorldInverse );
		renderer.setRenderTarget( target );
		renderer.render( scene, camera );
		const pixels = new Float32Array( SIZE * SIZE * 4 );
		renderer.readRenderTargetPixels( target, 0, 0, SIZE, SIZE, pixels );
		const colors = [];
		for ( let y = 1; y < SIZE; y += 3 ) for ( let x = 1; x < SIZE; x += 3 ) {

			// Rows from the top of the picture.
			const at = ( ( SIZE - 1 - y ) * SIZE + x ) * 4;
			for ( let k = 0; k < 3; k ++ ) colors.push( Number( pixels[ at + k ].toPrecision( 7 ) ) );

		}

		cases.push( { eye, colors } );

	}

	return { size: SIZE, first: 1, step: 3, cases };

} );
await browser.close();
console.log( JSON.stringify( { three: version, ...result } ) );
