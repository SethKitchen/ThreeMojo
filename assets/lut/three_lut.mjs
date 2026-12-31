// Reads the `.3dl` tables in this folder with three.js 0.188's LUT3dlLoader,
// as bytes and as floats, into fixture.json for tests/test_lut_3dl.mojo. Run
// it in this folder, where `three` is installed: `node three_lut.mjs`.
import { readFileSync, writeFileSync } from 'node:fs';
import { FloatType, UnsignedByteType } from 'three';
import { LUT3dlLoader } from 'three/examples/jsm/loaders/LUT3dlLoader.js';

const out = {};
for ( const name of [ 'table.3dl', 'small.3dl', 'uneven.3dl' ] ) {

	const text = readFileSync( name, 'utf8' );
	const read = ( type ) => {

		const { size, texture3D } = new LUT3dlLoader().setType( type ).parse( text );
		return { size, data: Array.from( texture3D.image.data ) };

	};

	out[ name ] = { byte: read( UnsignedByteType ), float: read( FloatType ) };

}

writeFileSync( 'fixture.json', JSON.stringify( out ) );
