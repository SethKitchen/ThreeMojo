// Copyright (c) 2026 Seth Kitchen, PE
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
//
// Writes <name>.json for each <name>.wrl: the objects that three.js r188's
// `VRMLLoader` builds, in the order of `traverse`, for
// `tests/test_vrml.mojo`. Run it with three 0.188.0 installed beside it:
// `node three_vrml.mjs`.

import { readFileSync, writeFileSync } from 'fs';
import { Texture, TextureLoader } from 'three';
import { VRMLLoader } from 'three/examples/jsm/loaders/VRMLLoader.js';

const version = JSON.parse( readFileSync( new URL( './node_modules/three/package.json', import.meta.url ), 'utf8' ) ).version;
if ( version !== '0.188.0' ) throw Error( `Expected three 0.188.0; got ${version}` );

console.warn = () => {};
console.error = () => {};

// Node loads no images: the texture keeps its URL and has no image.
TextureLoader.prototype.load = function ( url ) {

	const texture = new Texture();
	texture.userData.url = url;
	return texture;

};

const round = ( v ) => Number( Math.fround( v ).toPrecision( 9 ) );
const list = ( values ) => Array.from( values, round );

function indexOf( seen, value ) {

	if ( ! seen.includes( value ) ) seen.push( value );
	return seen.indexOf( value );

}

for ( const name of [ 'scene', 'faces', 'lines', 'solids', 'pixels', 'edges', 'r188' ] ) {

	const scene = new VRMLLoader().parse( readFileSync( new URL( `./${name}.wrl`, import.meta.url ), 'utf8' ), '' );
	const geometries = [], materials = [], textures = [];
	const objects = [];

	scene.traverse( ( o ) => {

		if ( o.isCamera ) throw Error( 'the port builds no cameras' );
		const out = {
			type: o.type,
			name: o.name,
			visible: o.visible,
			renderOrder: o.renderOrder === - Infinity ? 'low' : o.renderOrder,
			position: list( o.position ),
			quaternion: list( o.quaternion ),
			scale: list( o.scale ),
			children: o.children.length
		};
		objects.push( out );

		if ( o.geometry === undefined || o.isObject3D && o.material === undefined ) return;

		const g = o.geometry, m = o.material;
		out.geometry = indexOf( geometries, g );
		out.geometryData = { name: g.name, index: g.index ? Array.from( g.index.array ) : null };
		for ( const key of [ 'position', 'normal', 'uv', 'color' ] ) {

			if ( g.attributes[ key ] !== undefined ) out.geometryData[ key ] = list( g.attributes[ key ].array );

		}

		out.material = indexOf( materials, m );
		const data = out.materialData = {
			type: m.type,
			name: m.name,
			color: list( m.color ),
			opacity: m.opacity,
			transparent: m.transparent,
			side: m.side,
			vertexColors: m.vertexColors,
			depthWrite: m.depthWrite,
			depthTest: m.depthTest,
			fog: m.fog
		};
		if ( m.isMeshPhongMaterial ) {

			data.emissive = list( m.emissive );
			data.specular = list( m.specular );
			data.shininess = m.shininess;

		}

		if ( m.map ) {

			const t = m.map;
			const pixels = t.isDataTexture ? { width: t.image.width, height: t.image.height, data: Array.from( t.image.data ) } : null;
			data.map = {
				index: indexOf( textures, t ),
				name: t.name,
				url: t.userData.url ?? null,
				wrapS: t.wrapS,
				wrapT: t.wrapT,
				offset: list( t.offset ),
				repeat: list( t.repeat ),
				rotation: round( t.rotation ),
				center: list( t.center ),
				colorSpace: t.colorSpace,
				image: pixels
			};

		}

	} );

	const worldInfo = scene.userData.worldInfo ?? null;
	writeFileSync( new URL( `./${name}.json`, import.meta.url ), JSON.stringify( { objects, worldInfo } ) + '\n' );

}
