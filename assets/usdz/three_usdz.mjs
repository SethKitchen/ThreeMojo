// Writes assets/usdz/three.json: the `.usda` files that three.js 0.188's
// USDZExporter makes of the scenes in tests/test_usdz.mojo. Run it in Node,
// next to three@0.188.0:
//
//     npm install --no-save --package-lock=false three@0.188.0
//     node three_usdz.mjs > three.json
//
// `default` and `quick_look` are one scene with two sets of options, and
// `groups` is a scene of meshes that wear a list of materials.

import * as THREE from 'three';
import { USDZExporter } from 'three/addons/exporters/USDZExporter.js';
import { unzipSync, strFromU8 } from 'three/addons/libs/fflate.module.js';

// The exporter draws each texture on a canvas. The test reads only the names
// of the image files, so the canvas here is empty.
globalThis.ImageBitmap = class {};
const context = new Proxy( {}, { get: ( o, k ) => k === 'getImageData' ? ( x, y, w, h ) => ( { data: new Uint8ClampedArray( w * h * 4 ) } ) : () => {}, set: () => true } );
globalThis.document = { createElement: () => ( { getContext: () => context, toBlob: ( done ) => done( new Blob( [ new Uint8Array( 1 ) ] ) ) } ) };
console.warn = () => {};

// three.js makes geometries, materials, textures and objects of its own as it
// loads, and the files hold ids. Each scene counts from an id that is past
// them, and the test starts its scene with as many unused things.
function advance( first ) {
	for ( const Kind of [ THREE.BufferGeometry, THREE.MeshBasicMaterial, THREE.Texture, THREE.Object3D ] ) {
		let id = new Kind().id;
		if ( id >= first ) throw new Error( 'three.js already made ' + id );
		while ( id < first - 1 ) id = new Kind().id;
	}
}

function texture( wrap, channel, srgb, repeat, offset, rotation ) {
	const t = new THREE.Texture( Object.assign( new ImageBitmap(), { width: 2, height: 2 } ) );
	t.wrapS = t.wrapT = wrap;
	t.channel = channel;
	t.colorSpace = srgb ? THREE.SRGBColorSpace : THREE.NoColorSpace;
	t.repeat.set( ...repeat );
	t.offset.set( ...offset );
	t.rotation = rotation;
	return t;
}

const f32 = ( a, n ) => new THREE.BufferAttribute( new Float32Array( a ), n );

function world() {
	const t0 = texture( THREE.RepeatWrapping, 0, true, [ 2, 1 ], [ 0.5, 0.25 ], 0 );
	const t1 = texture( THREE.ClampToEdgeWrapping, 1, false, [ 1, 1 ], [ 0, 0 ], 0.5 );
	const t2 = texture( THREE.MirroredRepeatWrapping, 0, true, [ 0.5, 3 ], [ 0.1, 0.2 ], 0.25 );
	const m0 = new THREE.MeshStandardMaterial( { color: 0x8040ff, roughness: 0.5, metalness: 0.25 } );
	const m1 = new THREE.MeshPhysicalMaterial( { color: 0xc0ffee, map: t0, transparent: true, emissive: 0xff8000, emissiveIntensity: 2, emissiveMap: t1, normalMap: t2, aoMap: t0, aoMapIntensity: 0.5, roughnessMap: t1, metalnessMap: t2, alphaMap: t0, clearcoat: 0.5, clearcoatMap: t1, clearcoatRoughness: 0.25, ior: 1.5 } );
	const m2 = new THREE.MeshBasicMaterial();
	const m3 = new THREE.MeshStandardMaterial( { color: 0x123456, map: t1, alphaTest: 0.5, emissive: 0x010000 } );
	const m4 = new THREE.MeshPhysicalMaterial( { clearcoatRoughnessMap: t2, clearcoat: 0.75, opacity: 0.3, ior: 1.25 } );
	const box = new THREE.BufferGeometry();
	box.setAttribute( 'position', f32( [ - 1, - 1, 0, 1, - 1, 0, 1, 1, 0.1, - 1, 1, 1 / 3 ], 3 ) );
	box.setAttribute( 'normal', f32( [ 0, 0, 1, 0, 0, 1, 0, 0.6, 0.8, 1e-8, 0, 1 ], 3 ) );
	box.setAttribute( 'uv', f32( [ 0, 0, 1, 0, 1, 1, 0.123456789, 0.987654321 ], 2 ) );
	box.setAttribute( 'color', f32( [ 1, 0, 0, 0, 1, 0, 0, 0, 1, 0.5, 0.25, 12345678 ], 3 ) );
	box.setIndex( [ 0, 1, 2, 0, 2, 3 ] );
	const tri = new THREE.BufferGeometry();
	tri.setAttribute( 'position', f32( [ 0, 0, 0, 2, 0, 0, 0, 3, - 0.000001 ], 3 ) );
	tri.setAttribute( 'uv1', f32( [ 0, 0, 0.5, 0, 0, 1e-9 ], 2 ) );
	const named = ( o, name ) => { o.name = name; return o; };
	const n0 = named( new THREE.Mesh( box, m0 ), 'Box' );
	n0.position.set( 1, 2, 3 ); n0.scale.set( 2, 2, 2 );
	const n1 = named( new THREE.Mesh( box, m1 ), 'Box' );
	n1.quaternion.set( 0, 1, 0, 0 );
	n0.add( n1 );
	const n2 = named( new THREE.Mesh( tri, m3 ), '9 lives!' );
	n2.position.set( 0.1, - 0.5, 0 );
	const n3 = named( new THREE.Mesh( box, m0 ), 'Hidden' );
	n3.visible = false;
	const n4 = named( new THREE.Mesh( box, m2 ), 'Basic' );
	n4.add( named( new THREE.Object3D(), 'Under' ) );
	const n6 = named( new THREE.PerspectiveCamera( 50, 2, 0.1, 100 ), 'Eye' );
	n6.position.set( 0, 0, 5 );
	const n7 = new THREE.OrthographicCamera( - 2, 2, 1, - 1, 0.5, 50 );
	const n8 = new THREE.Object3D();
	n8.matrixAutoUpdate = false;
	n8.matrix.makeTranslation( 4, 5, 6 );
	n8.add( named( new THREE.Mesh( tri, m4 ), 'Box' ) );
	const scene = new THREE.Scene();
	scene.add( n0, n2, n3, n4, n6, n7, n8 );
	return scene;
}

// Meshes with a list of materials: `GeomSubset`s, one for each group.
function groups() {
	const red = new THREE.MeshStandardMaterial( { color: 0xff0000, flatShading: true } );
	const green = new THREE.MeshStandardMaterial( { color: 0x00ff00 } );
	const blue = new THREE.MeshBasicMaterial( { color: 0x0000ff } );
	const shape = new THREE.BufferGeometry();
	shape.setAttribute( 'position', f32( [ 0, 0, 0, 1, 0, 0, 1, 1, 0, 0, 1, 0 ], 3 ) );
	shape.setAttribute( 'normal', f32( [ 0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1 ], 3 ) );
	shape.setIndex( [ 0, 1, 2, 0, 2, 3, 0, 1, 3 ] );
	// One face, the last two and past the end, a material that is not there,
	// and part of a face.
	shape.addGroup( 0, 3, 1 );
	shape.addGroup( 3, Infinity, 0 );
	shape.addGroup( 0, 3, 5 );
	shape.addGroup( 2, 5, 2 );
	const bare = new THREE.BufferGeometry();
	bare.setAttribute( 'position', f32( [ 0, 0, 0, 1, 0, 0, 0, 1, 0 ], 3 ) );
	bare.addGroup( 0, 3, 0 );
	const scene = new THREE.Scene();
	const all = new THREE.Mesh( shape, [ red, green, blue ] );
	all.name = 'All';
	const flat = new THREE.Mesh( bare, [ red, red ] );
	flat.name = 'Flat';
	const one = new THREE.Mesh( bare, [ green ] );
	one.name = 'One';
	const hinge = new THREE.Object3D();
	hinge.name = 'Hinge';
	hinge.position.set( 1, 2, 3 );
	hinge.scale.set( 2, 2, 2 );
	hinge.pivot = new THREE.Vector3( 1, - 2, 0.5 );
	scene.add( all, flat, one, hinge );
	return scene;
}

async function files( scene, options ) {
	scene.updateMatrixWorld( true );
	const zip = unzipSync( await new USDZExporter().parseAsync( scene, options ) );
	const out = {};
	for ( const name in zip ) if ( name.endsWith( '.usda' ) ) out[ name ] = strFromU8( zip[ name ] );
	out.names = Object.keys( zip );
	return out;
}

advance( 10 );
const scene = world();
const result = {
	default: await files( scene, {} ),
	quick_look: await files( scene, {
		quickLookCompatible: true,
		includeAnchoringProperties: false,
		onlyVisible: false,
		ar: { anchoring: { type: 'image' }, planeAnchoring: { alignment: 'vertical' } },
	} ),
};
advance( 40 );
result.groups = await files( groups(), {} );
console.log( JSON.stringify( result, null, '\t' ) );
