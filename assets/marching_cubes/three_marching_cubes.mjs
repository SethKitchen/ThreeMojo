// Copyright (c) 2026 Seth Kitchen, PE
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
//
// Writes surfaces.json: the surfaces that three.js 0.188's MarchingCubes makes
// of the fields that tests/test_marching_cubes.mojo builds. Run it with three
// 0.188 installed beside it: `node three_marching_cubes.mjs > surfaces.json`.
import * as THREE from 'three';
import { MarchingCubes } from 'three/addons/objects/MarchingCubes.js';

const material = new THREE.MeshBasicMaterial();
const list = ( values ) => Array.from( values );

function surface( cubes ) {

	cubes.update();
	const index = list( cubes.indexArray.slice( 0, cubes.geometry.drawRange.count ) );
	const count = Math.max( ...index ) + 1;
	const out = {
		index,
		position: list( cubes.positionArray.slice( 0, count * 3 ) ),
		normal: list( cubes.normalArray.slice( 0, count * 3 ) ),
	};
	if ( cubes.enableUvs ) out.uv = list( cubes.uvArray.slice( 0, count * 2 ) );
	if ( cubes.enableColors ) out.color = list( cubes.colorArray.slice( 0, count * 3 ) );
	return out;

}

const out = {};

// Two balls with a color and a wall, then a third ball on the same field.
const balls = new MarchingCubes( 10, material, true, true );
balls.addBall( 0.45, 0.5, 0.52, 0.5, 12 );
balls.addBall( 0.62, 0.55, 0.43, 0.35, 12, new THREE.Color( 1, 0.25, 0 ) );
balls.addPlaneY( 2, 12 );
out.balls = surface( balls );
balls.addBall( 0.4, 0.4, 0.4, 0.3, 12 );
out.third = surface( balls );

// A ball taken away, two walls, a cell set by hand, and a blur of a half.
const blurred = new MarchingCubes( 8, material );
blurred.isolation = 60;
blurred.addBall( 0.5, 0.5, 0.5, 0.9, 10 );
blurred.addBall( 0.55, 0.45, 0.5, - 0.2, 20 );
blurred.addPlaneX( 1.5, 10 );
blurred.addPlaneZ( 1.5, 10 );
blurred.setCell( 4, 4, 4, 300 );
blurred.blur( 0.5 );
out.blurred = surface( blurred );
out.half = list( blurred.field );
blurred.blur();
out.whole = list( blurred.field );

console.log( JSON.stringify( out ) );
