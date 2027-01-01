// Writes three.json: the linear colors that three.js r188's `Sky` draws, for
// `tests/test_sky.mojo`. three.js draws them with WebGL 2 in headless
// Chromium, into a float render target with no tone mapping. Run it with
// Playwright and with `THREE` set to the folder that holds the
// `package.json` of three 0.188.0:
//
//   THREE=node_modules/three node three_sky.mjs > three.json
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
	const { Sky } = await import( 'three/addons/objects/Sky.js' );
	const SIZE = 16;
	const renderer = new THREE.WebGLRenderer();
	const target = new THREE.WebGLRenderTarget( SIZE, SIZE, { type: THREE.FloatType } );
	const mars = { rayleigh: 0.05, mieCoefficient: 0.75, mieDirectionalG: 0.55, mieDirectionalGSpread: 0.22,
		mieColor: [ 1, 1, 1 ], mieAlbedo: [ 0.95, 0.6, 0.48 ], absorptionScale: 0, sunSize: 0.66,
		cloudCoverage: 0.35, cloudDensity: 0.05, cloudElevation: 0.8 };
	const titan = { rayleigh: 1, mieCoefficient: 0.5, mieDirectionalG: 0.7, mieColor: [ 1, 1, 1 ],
		mieAlbedo: [ 0.9, 0.55, 0.25 ], absorptionScale: 50, absorptionColor: [ 0.1, 0.4, 1 ], sunSize: 0.11, cloudCoverage: 0.2 };
	const cases = [
		{ name: 'clear', look: [ 0.8, 0.35, 0.3 ], sun: [ - 0.3, 0.2, - 0.8 ], set: { cloudCoverage: 0 } },
		{ name: 'below', look: [ - 0.6, - 0.1, 0.1 ], sun: [ - 0.3, 0.2, - 0.8 ], set: {} },
		{ name: 'clouds', look: [ 0.8, 0.5, 0.3 ], sun: [ - 0.3, 0.4, - 0.8 ], set: {} },
		{ name: 'overcast', look: [ 0.1, 0.8, 0.4 ], sun: [ 0.3, 0.6, 0.5 ], set: { cloudCoverage: 0.9, cloudDensity: 0.8, time: 40 } },
		{ name: 'low_sun', look: [ 0, 0.15, - 1 ], sun: [ 0, 0.03, - 1 ], set: { rayleigh: 3, mieCoefficient: 0.025, mieDirectionalG: 0.7 } },
		{ name: 'night', look: [ 0, 0.4, - 1 ], sun: [ 0, - 0.3, - 1 ], set: { rayleigh: 2 } },
		{ name: 'mars', look: [ - 0.3, 0.3, - 0.8 ], sun: [ - 0.3, 0.2, - 0.8 ], set: mars },
		{ name: 'titan', look: [ - 0.3, 0.3, - 0.8 ], sun: [ - 0.3, 0.4, - 0.8 ], set: titan },
		{ name: 'disc', look: [ 0, 0.3, - 1 ], sun: [ 0, 0.3, - 1 ], fov: 2, set: { cloudCoverage: 0 } },
		{ name: 'no_disc', look: [ 0, 0.3, - 1 ], sun: [ 0, 0.3, - 1 ], fov: 2, set: { cloudCoverage: 0, showSunDisc: 0 } },
	];
	const out = [];
	for ( const c of cases ) {

		const sky = new Sky();
		// SwiftShader interpolates a triangle that goes behind the camera wrongly.
		// Small triangles keep such a triangle out of the picture.
		sky.geometry = new THREE.BoxGeometry( 1, 1, 1, 16, 16, 16 );
		sky.scale.setScalar( 10 );
		const uniforms = sky.material.uniforms;
		uniforms.sunPosition.value.fromArray( c.sun );
		for ( const key in c.set ) {

			const value = c.set[ key ];
			if ( Array.isArray( value ) ) uniforms[ key ].value.setRGB( ...value );
			else uniforms[ key ].value = value;

		}

		const scene = new THREE.Scene();
		scene.add( sky );
		const camera = new THREE.PerspectiveCamera( c.fov ?? 50, 1, 0.1, 100 );
		camera.lookAt( ...c.look );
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

		out.push( { ...c, fov: c.fov ?? 50, colors } );

	}

	return { size: SIZE, first: 1, step: 3, cases: out };

} );
await browser.close();
console.log( JSON.stringify( { three: version, ...result } ) );
