// Reads assets/3ds/fixture.3ds with three.js 0.188's TDSLoader, and writes
// assets/3ds/fixture.json for tests/test_tds.mojo. Run it in this folder,
// where `three` is installed: `node three_3ds.mjs`.
import { readFileSync, writeFileSync } from 'node:fs';
import { TDSLoader } from 'three/examples/jsm/loaders/TDSLoader.js';

// TextureLoader needs an image element. The images themselves are not read.
globalThis.document = { createElementNS: () => ( { addEventListener() {}, removeEventListener() {} } ) };

const file = readFileSync( 'fixture.3ds' );
const group = new TDSLoader().parse( file.buffer.slice( file.byteOffset, file.byteOffset + file.length ), '' );
const round = ( list ) => Array.from( list, ( v ) => Number( v.toPrecision( 9 ) ) );
const map = ( m ) => m ? { offset: m.offset.toArray(), repeat: m.repeat.toArray(), colorSpace: m.colorSpace } : null;
const material = ( m ) => ( {
	name: m.name, color: m.color.getHexString(), specular: m.specular.getHexString(),
	shininess: m.shininess, opacity: m.opacity, transparent: m.transparent,
	side: m.side, blending: m.blending, wireframe: m.wireframe,
	wireframeLinewidth: m.wireframeLinewidth,
	map: map( m.map ), bumpMap: map( m.bumpMap ), alphaMap: map( m.alphaMap ), specularMap: map( m.specularMap ),
} );
writeFileSync( 'fixture.json', JSON.stringify( {
	scale: group.scale.toArray(),
	meshes: group.children.map( ( mesh ) => ( {
		name: mesh.name,
		position: round( mesh.position.toArray() ),
		quaternion: round( mesh.quaternion.toArray() ),
		scale: round( mesh.scale.toArray() ),
		attrs: Object.fromEntries( Object.entries( mesh.geometry.attributes ).map( ( [ k, a ] ) => [ k, round( a.array ) ] ) ),
		index: Array.from( mesh.geometry.index.array ),
		groups: mesh.geometry.groups.map( ( g ) => [ g.start, g.count, g.materialIndex ] ),
		materials: [ mesh.material ].flat().map( material ),
		isArray: Array.isArray( mesh.material ),
	} ) ),
} ) );
