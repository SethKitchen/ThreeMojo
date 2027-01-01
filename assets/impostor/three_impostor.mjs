// Copyright (c) 2026 Seth Kitchen, PE
// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Noncommercial use is free; commercial use requires a paid license.
// See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

// Writes three.json, the reference values for tests/test_impostor.mojo.
// Run it with three 0.188:
//
//   npm install --no-save --package-lock=false three@0.188.0
//   node three_impostor.mjs > three.json
//
// The layout and the cameras come from three.js's own ImpostorAtlas.bake,
// with a renderer that keeps each camera and draws nothing. The card and the
// blends are node functions there, which only a GPU runs. So card, blendRow,
// linear and dither below are those functions in plain JavaScript, one line
// for each of theirs.

import * as THREE from 'three/webgpu';
import { ImpostorAtlas } from 'three/addons/utils/ImpostorAtlas.js';

const list = ( v ) => v.toArray();
const clamp = ( x, a, b ) => Math.min( Math.max( x, a ), b );
const fract = ( x ) => x - Math.floor( x );
const mix = ( a, b, t ) => a * ( 1 - t ) + b * t;

function object() {

	const root = new THREE.Group();
	root.position.set( 5, 0, - 3 );
	root.rotation.y = 0.5;
	root.scale.setScalar( 2 );
	const trunk = new THREE.Mesh( new THREE.BoxGeometry( 0.4, 2, 0.4 ) );
	trunk.position.y = 1;
	const crown = new THREE.Mesh( new THREE.BoxGeometry( 2, 1.5, 1 ) );
	crown.position.set( 0.25, 2.5, 0 );
	const hidden = new THREE.Mesh( new THREE.BoxGeometry( 9, 9, 9 ) );
	hidden.visible = false;
	root.add( trunk, crown, hidden );
	return root;

}

// A renderer that keeps the cameras of the views.
function recorder() {

	const views = [];
	const none = () => null;
	return {
		views,
		initialized: true,
		getRenderTarget: none, setRenderTarget: none, getMRT: none, setMRT: none,
		getClearColor: () => new THREE.Vector4(), setClearColor: none, getClearAlpha: () => 0,
		getRenderObjectFunction: none, setRenderObjectFunction: none, clear: none,
		render( scene, camera ) {

			if ( scene.isScene !== true ) return;
			views.push( {
				position: list( camera.position ), matrix: list( camera.matrixWorldInverse ),
				projection: list( camera.projectionMatrix )
			} );

		}
	};

}

function layout( set ) {

	const atlas = new ImpostorAtlas( object() );
	Object.assign( atlas, set );
	const renderer = recorder();
	atlas.bake( renderer );
	return { atlas, json: {
		center: list( atlas.center ), halfWidth: atlas.halfWidth, halfHeights: atlas.halfHeights,
		tileSize: list( atlas.tileSize ), radius: atlas.boundingSphere.radius,
		elevations: atlas._getElevations(), anchors: atlas._getRowAnchors(), views: renderer.views
	} };

}

const X = [ - 1, 1, 1, - 1 ], Y = [ 0, 0, 1, 1 ];

function card( atlas, toCamera, perspective ) {

	const { center, halfWidth, halfHeights, azimuths } = atlas;
	const anchors = atlas._getRowAnchors(), elevations = atlas._getElevations();
	const rows = elevations.length;
	const rowScale = rows > 1 ? ( rows - 1 ) / ( elevations[ rows - 1 ] - elevations[ 0 ] ) : 0;
	const length = toCamera.length();
	const forward = toCamera.clone().normalize();
	const flat = Math.max( Math.hypot( toCamera.x, toCamera.z ), 1e-6 );
	const right = new THREE.Vector3( toCamera.z, 0, - toCamera.x ).divideScalar( flat );
	const up = new THREE.Vector3().crossVectors( forward, right );
	const turn = Math.atan2( toCamera.x, toCamera.z ) * azimuths / ( 2 * Math.PI ) + azimuths;
	const row = clamp( ( Math.atan2( toCamera.y, flat ) - elevations[ 0 ] ) * rowScale, 0, rows - 1 );
	const rowA = Math.floor( row ), rowB = Math.min( rowA + 1, rows - 1 );
	const anchor = center.y * flat / Math.max( length, 1e-6 );
	const shiftA = anchors[ rowA ] - anchor, shiftB = anchors[ rowB ] - anchor;
	const bottom = Math.min( shiftA - halfHeights[ rowA ], shiftB - halfHeights[ rowB ] );
	const top = Math.max( shiftA + halfHeights[ rowA ], shiftB + halfHeights[ rowB ] );
	const eye = center.clone().add( toCamera );
	const scale = Math.max( 1 - halfWidth / Math.max( length, 1e-6 ), 0.5 );
	const corners = X.map( ( x, i ) => {

		const point = center.clone().addScaledVector( right, x * halfWidth ).addScaledVector( up, mix( bottom, top, Y[ i ] ) );
		if ( perspective ) return list( point.sub( eye ).multiplyScalar( scale ).add( eye ) );
		return list( point.addScaledVector( forward, - halfWidth * THREE.MathUtils.smoothstep( point.y, 0, center.y * 1.2 ) ) );

	} );
	return {
		toCamera: list( toCamera ), perspective, forward: list( forward ), view: Math.floor( turn ) % azimuths,
		blend: fract( turn ), row, bottom: bottom + anchor, top: top + anchor, corners
	};

}

// The blend of two values and two coverages in one row, and of two rows.
const value = ( v, w ) => {

	const coverage = w.reduce( ( a, b ) => a + b );
	return { coverage, rgb: [ 0, 1, 2 ].map( ( c ) => v.reduce( ( s, x, i ) => s + x[ c ] * w[ i ], 0 ) / Math.max( coverage, 1e-4 ) ) };

};

const row = ( s, blend ) => [ s.alphaA * ( 1 - blend ), s.alphaB * blend ];

function linear( lower, upper, blend, rowBlend ) {

	const weights = [ ...row( lower, blend ).map( ( w ) => w * ( 1 - rowBlend ) ), ...row( upper, blend ).map( ( w ) => w * rowBlend ) ];
	const { coverage, rgb } = value( [ lower.a, lower.b, upper.a, upper.b ], weights );
	const solid = mix( Math.max( lower.alphaA, lower.alphaB ), Math.max( upper.alphaA, upper.alphaB ), rowBlend );
	return [ ...rgb, mix( coverage, solid, 0.5 ) ];

}

function dither( views, blend ) {

	const { coverage, rgb } = value( [ views.a, views.b ], row( views, blend ) );
	return [ ...rgb, mix( coverage, Math.max( views.alphaA, views.alphaB ), 0.5 ) ];

}

function ditherRow( x, y, at ) {

	const noise = fract( fract( ( Math.floor( x ) + 23 ) * 0.06711056 + ( Math.floor( y ) + 47 ) * 0.00583715 ) * 52.9829189 );
	return Math.floor( at ) + ( fract( at ) >= noise ? 1 : 0 );

}

const { atlas, json } = layout( { azimuths: 5, elevations: 3, maxElevation: 0.9, tileWidth: 32 } );
const flat = layout( { azimuths: 4, elevations: 1, tileWidth: 48 } );
const at = ( x, y, z ) => new THREE.Vector3( x, y, z );
const lower = { a: [ 1, 0, 0 ], b: [ 0, 1, 0 ], alphaA: 1, alphaB: 0.5 };
const upper = { a: [ 0, 0, 1 ], b: [ 1, 1, 0 ], alphaA: 0.25, alphaB: 1 };
const rows = [];
for ( let y = 0; y < 4; y ++ ) for ( let x = 0; x < 16; x ++ ) rows.push( ditherRow( x + 0.5, y + 0.5, 1.4 ) );

console.log( JSON.stringify( {
	three: THREE.REVISION,
	rows: json,
	horizon: flat.json,
	cards: [
		card( atlas, at( 3, 2, 10 ), true ), card( atlas, at( - 4, - 1, - 6 ), true ), card( atlas, at( 0.5, 9, 0.25 ), true ),
		card( atlas, at( 0.25, 0.5, 1 ), true ), card( atlas, at( 1, 2, - 1 ), false )
	],
	flatCard: card( flat.atlas, at( - 2, 1, 5 ), false ),
	linear: linear( lower, upper, 0.25, 0.4 ),
	dither: dither( lower, 0.25 ),
	ditherRows: rows
}, null, '\t' ) );
