// Reads the lamps in this folder with three.js 0.188's IESLoader, in each of
// its three types, and writes fixture.json for tests/test_ies.mojo: the size
// of the texture, every 37th value, the sum of all of them, and how many are
// NaN. Run it in this folder, where `three` is installed: `node three_ies.mjs`.
import { readFileSync, writeFileSync } from 'node:fs';
import { FloatType, HalfFloatType, UnsignedByteType } from 'three';
import { IESLoader } from 'three/examples/jsm/loaders/IESLoader.js';

const out = {};
for ( const name of [ 'quadrant.ies', 'full.ies', 'backward.ies', 'fraction.ies', 'wide.ies', 'round.ies' ] ) {

	const text = readFileSync( name, 'utf8' );
	out[ name ] = {};

	for ( const [ key, type ] of [ [ 'byte', UnsignedByteType ], [ 'half', HalfFloatType ], [ 'float', FloatType ] ] ) {

		const loader = new IESLoader();
		loader.type = type;
		const { data, width, height } = loader.parse( text ).image;
		const values = Array.from( data );
		out[ name ][ key ] = {
			length: values.length, width, height,
			sample: values.filter( ( v, i ) => i % 37 === 0 ),
			sum: values.reduce( ( a, v ) => Number.isNaN( v ) ? a : a + v, 0 ),
			nans: values.filter( Number.isNaN ).length,
		};

	}

}

writeFileSync( 'fixture.json', JSON.stringify( out ) );
