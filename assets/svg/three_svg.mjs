// Reads the SVG files here with three.js 0.188's SVGLoader and writes, for
// each path, its color, style, curves, points, shapes and strokes into
// fixture.json and elements.json. It also makes the strokes of strokes.json
// again, from the points and styles that file has. Node has no DOM, so jsdom
// 26 gives one. It has no `sheet` on an SVG `style` element, so the CSS goes
// through an HTML one. Run it in this folder, where `three` and `jsdom` are
// installed: `node three_svg.mjs`.
import { readFileSync, writeFileSync } from 'node:fs';
import { JSDOM } from 'jsdom';
import { Vector2 } from 'three';
import { SVGLoader } from 'three/examples/jsm/loaders/SVGLoader.js';

console.warn = () => {};
const { window } = new JSDOM( '<!DOCTYPE html>' );
globalThis.DOMParser = window.DOMParser;
globalThis.CSSRule = window.CSSRule ?? { STYLE_RULE: 1 };
Object.defineProperty( window.SVGElement.prototype, 'sheet', { get() {

	if ( this.localName !== 'style' ) return null;
	const style = window.document.createElement( 'style' );
	style.textContent = this.textContent;
	window.document.head.appendChild( style );
	return style.sheet;

} } );

const digits = ( values, n ) => Array.from( values, ( v ) => Number( v.toPrecision( n ) ) );
const flat = ( points, n = 12 ) => digits( points.flatMap( ( p ) => [ p.x, p.y ] ), n );

function curve( c ) {

	if ( c.type === 'EllipseCurve' ) {

		return { type: 'ellipse', v: digits( [ c.aX, c.aY, c.xRadius, c.yRadius, c.aStartAngle, c.aEndAngle, c.aClockwise ? 1 : 0, c.aRotation ], 12 ) };

	}

	return { type: c.type, v: flat( [ c.v0, c.v1, c.v2, c.v3 ].filter( Boolean ) ) };

}

// The strokes of the paths in `without` are left out: their curves meet in
// line, where a join's miter is a quotient of two roundings.
function read( name, without ) {

	const { paths } = new SVGLoader().parse( readFileSync( name, 'utf8' ) );
	return { paths: paths.map( ( path, at ) => {

		const { node, style } = path.userData;
		const wanted = {};
		for ( const key of [ 'color', 'fill', 'fillOpacity', 'fillRule', 'opacity', 'stroke', 'strokeOpacity', 'strokeWidth', 'strokeLineJoin', 'strokeLineCap', 'strokeMiterLimit', 'visibility', 'display' ] ) wanted[ key ] = style[ key ] ?? null;
		const subPaths = path.subPaths.map( ( sub ) => ( { autoClose: sub.autoClose, curves: sub.curves.map( curve ), points: flat( sub.getPoints() ) } ) );
		const strokes = path.subPaths.map( ( sub ) => {

			if ( without.includes( at ) ) return null;
			const geometry = SVGLoader.pointsToStroke( sub.getPoints(), style );
			if ( geometry === null ) return { position: [], uv: [] };
			return { position: digits( geometry.attributes.position.array, 9 ), uv: digits( geometry.attributes.uv.array, 9 ) };

		} );
		const shapes = SVGLoader.createShapes( path ).map( ( shape ) => ( { outline: flat( shape.getPoints() ), holes: shape.holes.map( ( hole ) => flat( hole.getPoints() ) ) } ) );
		return { node: node.nodeName, color: path.color.toArray(), style: wanted, subPaths, shapes, strokes };

	} ) };

}

writeFileSync( 'fixture.json', JSON.stringify( read( 'fixture.svg', [ 2, 3 ] ) ) );
writeFileSync( 'elements.json', JSON.stringify( read( 'elements.svg', [] ) ) );

const { strokes } = JSON.parse( readFileSync( 'strokes.json', 'utf8' ) );
for ( const s of strokes ) {

	const points = [], position = [], normal = [], uv = [];
	for ( let i = 0; i < s.points.length; i += 2 ) points.push( new Vector2( s.points[ i ], s.points[ i + 1 ] ) );
	const style = SVGLoader.getStrokeStyle( s.width, '#000', s.join, s.cap, s.limit );
	s.count = SVGLoader.pointsToStrokeWithBuffers( points, style, 3, 0.001, position, normal, uv );
	s.position = digits( position, 11 );
	s.uv = digits( uv, 11 );

}

writeFileSync( 'strokes.json', JSON.stringify( { strokes } ) );
