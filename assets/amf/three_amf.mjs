// Copyright (c) 2026 Seth Kitchen, PE
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
//
// Writes fixture.json: what three.js r188's `AMFLoader.parse` makes of
// fixture.amf and fixture.zip, for `tests/test_amf.mojo`. Run it with
// three 0.188.0 and jsdom 26 installed beside it:
// `node three_amf.mjs > fixture.json`.

import { readFileSync } from 'fs';
import { JSDOM } from 'jsdom';
import { AMFLoader } from 'three/examples/jsm/loaders/AMFLoader.js';

const version = JSON.parse( readFileSync( new URL( './node_modules/three/package.json', import.meta.url ), 'utf8' ) ).version;
if ( version !== '0.188.0' ) throw Error( `Expected three 0.188.0; got ${version}` );

globalThis.DOMParser = new JSDOM().window.DOMParser;
console.warn = console.log = () => {};

const list = ( attribute ) => attribute ? Array.from( attribute.array, ( v ) => Number( v.toPrecision( 9 ) ) ) : null;
const out = {};

for ( const file of [ 'fixture.amf', 'fixture.zip' ] ) {

	const bytes = readFileSync( new URL( `./${file}`, import.meta.url ) );
	const group = new AMFLoader().parse( bytes.buffer.slice( bytes.byteOffset, bytes.byteOffset + bytes.byteLength ) );
	out[ file ] = {
		name: group.name,
		author: group.userData.author,
		objects: group.children.map( ( object ) => ( {
			name: object.name,
			meshes: object.children.map( ( mesh ) => ( {
				position: list( mesh.geometry.attributes.position ),
				normal: list( mesh.geometry.attributes.normal ),
				index: Array.from( mesh.geometry.index.array ),
				material: {
					name: mesh.material.name,
					color: mesh.material.color.getHexString(),
					transparent: mesh.material.transparent,
					opacity: mesh.material.opacity,
					flat: mesh.material.flatShading
				}
			} ) )
		} ) )
	};

}

process.stdout.write( JSON.stringify( out ) + '\n' );
