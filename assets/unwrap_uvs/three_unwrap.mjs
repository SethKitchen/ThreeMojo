// Copyright (c) 2026 Seth Kitchen, PE
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
//
// Writes atlases.json: the atlases that three.js 0.188's unwrapUVs makes of a
// sphere and a torus, for tests/test_unwrap_uvs.mojo. The shapes are written
// too. A chart grows until a normal passes a limit, so a vertex that differs
// in its last digit can change the charts. Run it with three 0.188 installed
// beside it: `node three_unwrap.mjs > atlases.json`.
import * as THREE from 'three';
import { unwrapUVs } from 'three/addons/utils/unwrapUVs.js';

const list = ( values ) => Array.from( values );
const shapes = {
	sphere: new THREE.SphereGeometry( 1, 32, 16 ),
	torus: new THREE.TorusGeometry( 1, 0.4, 12, 36 )
};

const out = {};

for ( const [ name, geometry ] of Object.entries( shapes ) ) {

	const entry = { position: list( geometry.attributes.position.array ), uv: list( geometry.attributes.uv.array ), index: list( geometry.index.array ) };

	for ( const mode of [ 'lightmap', 'normal' ] ) {

		const mesh = new THREE.Mesh( geometry );
		const atlas = unwrapUVs( mesh, { mode } );
		entry[ mode ] = {
			density: atlas.texelsPerUnit,
			boxes: atlas.charts.flatMap( ( c ) => [ c.x, c.y, c.width, c.height ] ),
			source: list( atlas.meshes[ 0 ].sourceVertices ),
			faces: list( atlas.meshes[ 0 ].faceCharts ),
			single: atlas.warnings.singleTriangleCharts,
			result: list( mesh.geometry.attributes.uv1.array )
		};

	}

	out[ name ] = entry;

}

console.log( JSON.stringify( out ) );
