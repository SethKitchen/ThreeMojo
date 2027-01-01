# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Reports as one HTML file, with charts.

`web_page` gives a page that needs no other file and no network. It follows
the light or the dark mode of the reader. These give the parts of its body:

- `WebChart` draws values over time, with lines, dots and limits. A pointer on
  the chart shows the values, and a table below it holds them all.
- `web_bars` draws a bar for each name.
- `web_tile` shows one number, and `web_badge` a status.
- `web_table` shows rows of text.

Each function escapes the texts that it takes, so a name from a file cannot
add a tag. The `body` of `web_page` and `web_card` is HTML, and the caller must
make it with these functions or with `html_escape`.
"""

from extensions.visual.ticks import tick_step, tick_text
from loaders.js_number import js_to_fixed
from std.math import ceil, floor, isfinite, isnan

comptime WEB_STATUSES = 5
"""The number of statuses."""
comptime MAX_WEB_SERIES = 3
"""The most series of a chart. Their colors stay apart for a reader who does
not see all colors."""
comptime _WIDTH = 460.0
comptime _HEIGHT = 230.0
comptime _LEFT = 44.0
comptime _RIGHT = 50.0
comptime _TOP = 14.0
comptime _BOTTOM = 26.0


@fieldwise_init
struct WebStatus(Equatable, ImplicitlyCopyable, Writable):
    """How good a value is."""

    var value: Int
    """The number of the status, from 0 to 4."""

    def is_valid(self) -> Bool:
        """Return True if this names a status.

        Returns:
            Whether the value is from 0 to 4.
        """
        return 0 <= self.value < WEB_STATUSES


comptime STATUS_PLAIN = WebStatus(0)
comptime STATUS_GOOD = WebStatus(1)
comptime STATUS_WARNING = WebStatus(2)
comptime STATUS_SERIOUS = WebStatus(3)
comptime STATUS_CRITICAL = WebStatus(4)


def _status_class(status: WebStatus) raises -> String:
    """Return the class of a status in the style sheet."""
    if not status.is_valid():
        raise Error("A status must be one of the 5 statuses")
    var names: List[String] = [
        "plain",
        "good",
        "warning",
        "serious",
        "critical",
    ]
    return names[status.value]


def html_escape(text: String) -> String:
    """Return a text that is safe in HTML and in its attributes.

    Args:
        text: The text.

    Returns:
        The text with the marks `&`, `<`, `>`, `"` and `'` as references.
    """
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
        .replace("'", "&#39;")
    )


def _number(value: Float64, decimals: Int) raises -> String:
    """Return a number with its decimals, and commas for the thousands."""
    var text = js_to_fixed(value, decimals)
    var sign = String()
    if text.startswith("-"):
        sign = "-"
        var rest = String(text[byte=1:])
        text = rest^
    var whole = text.find(".").or_else(text.byte_length())
    var out = String(text[byte=whole:])
    while whole > 3:
        out = String(",", text[byte = whole - 3 : whole], out)
        whole -= 3
    return String(sign, text[byte=:whole], out)


def web_number(value: Float64, decimals: Int = 0) raises -> String:
    """Return a number for a reader.

    Args:
        value: The number, finite.
        decimals: The decimals, from 0 to 6.

    Returns:
        The number, such as `12,450` or `-0.5`.

    Raises:
        Error: If the number is not finite or has more than 15 digits before
            the point, or the decimals are out of range.
    """
    if not 0 <= decimals <= 6:
        raise Error("A number in a report has from 0 to 6 decimals")
    if not abs(value) < 1e15:
        raise Error("A number in a report must be finite and below 1e15")
    return _number(value, decimals)


@fieldwise_init
struct WebSeries(Copyable, Movable):
    """The values of one thing at each place of a chart."""

    var name: String
    """The name in the legend."""
    var values: List[Float64]
    """A value for each place, or NaN for a gap."""
    var joined: Bool
    """True for a line, and False for dots."""


@fieldwise_init
struct WebLimit(Copyable, Movable):
    """A level to compare the values with, such as a goal."""

    var name: String
    """The name beside the line."""
    var level: Float64
    """The level, in the unit of the values."""


struct WebChart(Copyable, Movable):
    """Values over time."""

    var title: String
    """What the chart shows."""
    var unit: String
    """The unit of the values."""
    var decimals: Int
    """The decimals of a value."""
    var places: List[Float64]
    """The place of each value from left to right, such as the day."""
    var names: List[String]
    """The name of each place, such as the date."""
    var series: List[WebSeries]
    """The series, in the order of their colors."""
    var limits: List[WebLimit]
    """The levels to compare with."""

    def __init__(
        out self,
        title: String,
        unit: String,
        decimals: Int,
        var places: List[Float64],
        var names: List[String],
    ) raises:
        """Create a chart with no series.

        Args:
            title: What the chart shows.
            unit: The unit of the values.
            decimals: The decimals of a value, from 0 to 6.
            places: The places, in order from left to right.
            names: The name of each place.

        Raises:
            Error: If there is no place, the places do not ascend, they are
                not finite, or each does not have one name.
        """
        if len(places) == 0 or len(places) != len(names):
            raise Error("A chart needs a name for each place")
        for k in range(len(places)):  # pragma: no branch
            if not isfinite(places[k]) or (
                k > 0 and not places[k] > places[k - 1]
            ):
                raise Error("The places of a chart must ascend")
        _ = web_number(0, decimals)
        self.title = title
        self.unit = unit
        self.decimals = decimals
        self.places = places^
        self.names = names^
        self.series = []
        self.limits = []

    def add_series(
        mut self, name: String, var values: List[Float64], joined: Bool
    ) raises:
        """Add a series.

        Args:
            name: The name in the legend.
            values: A value for each place, or NaN for a gap.
            joined: True for a line, and False for dots.

        Raises:
            Error: If there are too many series, a place has no value, no
                value is a number, or a value is 1e15 or more.
        """
        if len(self.series) == MAX_WEB_SERIES:
            raise Error("A chart has at most 3 series")
        if len(values) != len(self.places):
            raise Error("A series needs a value for each place")
        var known = 0
        for value in values:  # pragma: no branch
            if not isnan(value):
                _ = web_number(value)
                known += 1
        if known == 0:
            raise Error("A series needs a value that is a number")
        self.series.append(WebSeries(name, values^, joined))

    def add_limit(mut self, name: String, level: Float64) raises:
        """Add a level to compare with.

        Args:
            name: The name beside the line.
            level: The level.

        Raises:
            Error: If the level is not finite, or is 1e15 or more.
        """
        _ = web_number(level)
        self.limits.append(WebLimit(name, level))

    def html(self) raises -> String:
        """Return the chart, its legend and its table.

        Returns:
            The HTML of a figure.

        Raises:
            Error: If the chart has no series.
        """
        if len(self.series) == 0:
            raise Error("A chart needs a series")
        var out = String(
            '<figure class="chart"><figcaption>',
            html_escape(self.title),
            ' <span class="unit">',
            html_escape(self.unit),
            "</span></figcaption>",
        )
        if len(self.series) > 1:
            out += '<div class="legend">'
            for k in range(len(self.series)):  # pragma: no branch
                out += String(
                    '<span><i class="',
                    "line" if self.series[k].joined else "dot",
                    " s",
                    k + 1,
                    '"></i>',
                    html_escape(self.series[k].name),
                    "</span>",
                )
            out += "</div>"
        out += self._drawing()
        out += self._table()
        return out + "</figure>"

    def _table(self) raises -> String:
        """Return every value as a table that opens."""
        var head: List[String] = [""]
        for one in self.series:  # pragma: no branch
            head.append(one.name)
        var rows = List[List[String]]()
        for k in range(len(self.places)):  # pragma: no branch
            var row: List[String] = [self.names[k]]
            for one in self.series:  # pragma: no branch
                row.append(
                    "" if isnan(one.values[k]) else web_number(
                        one.values[k], self.decimals
                    )
                )
            rows.append(row^)
        return String(
            "<details><summary>Show the table</summary>",
            web_table(head, rows),
            "</details>",
        )

    def _scale(self) raises -> Tuple[Float64, Float64, Float64]:
        """Return the lowest and the highest level, and the step of ticks."""
        var low = Float64.max_finite
        var high = -Float64.max_finite
        for one in self.series:  # pragma: no branch
            for value in one.values:  # pragma: no branch
                if not isnan(value):
                    low = min(low, value)
                    high = max(high, value)
        for one in self.limits:
            low = min(low, one.level)
            high = max(high, one.level)
        if high - low < 1e-9 * max(abs(high), 1.0):
            var room = max(abs(high) * 0.05, 1.0)
            low -= room
            high += room
        var step = tick_step(low, high, 5)
        return (floor(low / step) * step, ceil(high / step) * step, step)

    def _across(self, k: Int) -> Float64:
        """Return the distance of a place from the left."""
        var first = self.places[0]
        var span = self.places[len(self.places) - 1] - first
        if span == 0:
            return (_LEFT + _WIDTH - _RIGHT) / 2
        return _LEFT + (self.places[k] - first) / span * (
            _WIDTH - _LEFT - _RIGHT
        )

    def _drawing(self) raises -> String:
        """Return the SVG."""
        var scale = self._scale()
        var low = scale[0]
        var high = scale[1]
        var step = scale[2]

        def down(level: Float64) {imm} -> Float64:
            return _TOP + (high - level) / (high - low) * (
                _HEIGHT - _TOP - _BOTTOM
            )

        var out = String(
            '<svg viewBox="0 0 ',
            _place(_WIDTH),
            " ",
            _place(_HEIGHT),
            '" role="img" aria-label="',
            html_escape(self.title),
            '">',
        )
        var right = _place(_WIDTH - _RIGHT)
        for k in range(
            Int(round((high - low) / step)) + 1
        ):  # pragma: no branch
            var level = low + Float64(k) * step
            var y = _place(down(level))
            out += String(
                '<line class="grid" x1="',
                _place(_LEFT),
                '" x2="',
                right,
                '" y1="',
                y,
                '" y2="',
                y,
                '"/><text class="tick" text-anchor="end" x="',
                _place(_LEFT - 6),
                '" y="',
                _place(down(level) + 4),
                '">',
                tick_text(level, step),
                "</text>",
            )
        out += self._place_names()
        for one in self.limits:
            var y = _place(down(one.level))
            out += String(
                '<line class="limit" x1="',
                _place(_LEFT),
                '" x2="',
                right,
                '" y1="',
                y,
                '" y2="',
                y,
                '"/><text class="tick" x="',
                _place(_LEFT + 4),
                '" y="',
                _place(down(one.level) - 4),
                '">',
                html_escape(one.name),
                " ",
                web_number(one.level, self.decimals),
                "</text>",
            )
        for s in range(len(self.series)):  # pragma: no branch
            ref one = self.series[s]
            var path = String()
            var last = 0
            var open = False
            var dots = String()
            for k in range(len(one.values)):  # pragma: no branch
                if isnan(one.values[k]):
                    open = open and one.joined
                    continue
                last = k
                var x = _place(self._across(k))
                var y = _place(down(one.values[k]))
                if one.joined:
                    path += String("L" if open else "M", x, " ", y)
                    open = True
                else:
                    dots += _dot(x, y, s, 4)
            if one.joined:
                out += String('<path class="l', s + 1, '" d="', path, '"/>')
                dots = _dot(
                    _place(self._across(last)),
                    _place(down(one.values[last])),
                    s,
                    4,
                )
                # The last value, beside the end of its line.
                dots += String(
                    '<text class="end" x="',
                    _place(self._across(last) + 8),
                    '" y="',
                    _place(down(one.values[last]) + 4),
                    '">',
                    web_number(one.values[last], self.decimals),
                    "</text>",
                )
            out += dots
        out += String(
            '<line class="cross" y1="',
            _place(_TOP),
            '" y2="',
            _place(_HEIGHT - _BOTTOM),
            '"/>',
        )
        for k in range(len(self.places)):  # pragma: no branch
            out += self._target(k)
        return out + "</svg>"

    def _place_names(self) -> String:
        """Return up to four names of places, with room between them."""
        var out = String()
        var end = -100.0
        var last = len(self.places) - 1
        var wanted = min(last, 3)
        for t in range(wanted + 1):  # pragma: no branch
            var goal = self._across(0) + (
                self._across(last) - self._across(0)
            ) * Float64(t) / Float64(max(wanted, 1))
            var best = 0
            for k in range(last + 1):  # pragma: no branch
                if abs(self._across(k) - goal) < abs(self._across(best) - goal):
                    best = k
            var x = self._across(best)
            if x - end < 80:
                continue
            end = x
            out += String(
                '<text class="tick" text-anchor="middle" x="',
                _place(x),
                '" y="',
                _place(_HEIGHT - 8),
                '">',
                html_escape(self.names[best]),
                "</text>",
            )
        return out

    def _target(self, k: Int) raises -> String:
        """Return the column that shows the values of a place."""
        var last = len(self.places) - 1
        var x = self._across(k)
        var left = _LEFT if k == 0 else (x + self._across(k - 1)) / 2
        var right = (
            _WIDTH - _RIGHT if k == last else (x + self._across(k + 1)) / 2
        )
        var tip = html_escape(self.names[k])
        for s in range(len(self.series)):  # pragma: no branch
            ref one = self.series[s]
            if not isnan(one.values[k]):
                tip += String(
                    "\n",
                    s + 1,
                    "\t",
                    web_number(one.values[k], self.decimals),
                    " ",
                    html_escape(self.unit),
                    "\t",
                    html_escape(one.name),
                )
        return String(
            '<rect class="target" tabindex="0" x="',
            _place(left),
            '" y="',
            _place(_TOP),
            '" width="',
            _place(right - left),
            '" height="',
            _place(_HEIGHT - _TOP - _BOTTOM),
            '" data-x="',
            _place(x),
            '" data-tip="',
            tip,
            '"/>',
        )


def _place(value: Float64) -> String:
    """Return a length of the drawing with one decimal."""
    return String(round(value * 10) / 10)


def _dot(x: String, y: String, series: Int, radius: Int) -> String:
    """Return a dot of a series."""
    return String(
        '<circle class="d',
        series + 1,
        '" cx="',
        x,
        '" cy="',
        y,
        '" r="',
        radius,
        '"/>',
    )


@fieldwise_init
struct WebBar(Copyable, Movable):
    """One bar."""

    var name: String
    """The name beside the bar."""
    var value: Float64
    """The value, 0 or more."""
    var note: String
    """What a pointer on the bar also shows, or an empty text."""


def web_bars(
    title: String, unit: String, decimals: Int, bars: List[WebBar]
) raises -> String:
    """Return a bar for each name, from one baseline.

    Args:
        title: What the bars show.
        unit: The unit of the values.
        decimals: The decimals of a value, from 0 to 6.
        bars: The bars, from the top.

    Returns:
        The HTML of a figure.

    Raises:
        Error: If there is no bar, or a value is negative or not finite.
    """
    var most = 0.0
    for bar in bars:
        if not bar.value >= 0:
            raise Error("A bar must be 0 or more")
        most = max(most, bar.value)
    if len(bars) == 0:
        raise Error("A bar chart needs a bar")
    var out = String(
        '<figure class="chart"><figcaption>',
        html_escape(title),
        ' <span class="unit">',
        html_escape(unit),
        '</span></figcaption><div class="bars">',
    )
    for bar in bars:  # pragma: no branch
        var value = web_number(bar.value, decimals)
        var share = bar.value / most * 100 if most > 0 else 0.0
        out += String(
            '<div class="name">',
            html_escape(bar.name),
            '</div><div class="bar" tabindex="0" data-tip="',
            html_escape(bar.name),
            "\n1\t",
            value,
            " ",
            html_escape(unit),
            "\t",
            html_escape(bar.note),
            '"><i style="width:',
            _place(share * 0.8),
            '%"></i><b>',
            value,
            "</b></div>",
        )
    return out + "</div></figure>"


def web_table(head: List[String], rows: List[List[String]]) raises -> String:
    """Return rows of text.

    Args:
        head: The name of each column.
        rows: The cells of each row.

    Returns:
        The HTML of a table that scrolls on a narrow screen.

    Raises:
        Error: If a row does not have a cell for each name.
    """
    var out = String('<div class="scroll"><table><thead><tr>')
    for name in head:
        out += String("<th>", html_escape(name), "</th>")
    out += "</tr></thead><tbody>"
    for row in rows:
        if len(row) != len(head):
            raise Error("A row of a table needs a cell for each column")
        out += "<tr>"
        for cell in row:
            out += String("<td>", html_escape(cell), "</td>")
        out += "</tr>"
    return out + "</tbody></table></div>"


def web_badge(status: WebStatus, text: String) raises -> String:
    """Return a status with its mark and its name.

    Args:
        status: The status.
        text: The name.

    Returns:
        The HTML.

    Raises:
        Error: If the status is not valid.
    """
    return String(
        '<span class="badge ',
        _status_class(status),
        '"><i></i>',
        html_escape(text),
        "</span>",
    )


def web_tile(
    label: String,
    value: String,
    note: String,
    status: WebStatus = STATUS_PLAIN,
    state: String = "",
) raises -> String:
    """Return one number with its name.

    Args:
        label: The name of the number.
        value: The number and its unit.
        note: A short text below it.
        status: How good the number is.
        state: The name of the status. An empty text shows no badge.

    Returns:
        The HTML.

    Raises:
        Error: If the status is not valid.
    """
    var badge = web_badge(status, state)
    return String(
        '<div class="tile"><div class="label">',
        html_escape(label),
        '</div><div class="value">',
        html_escape(value),
        "</div>",
        badge if state.byte_length() > 0 else String(),
        '<div class="note">',
        html_escape(note),
        "</div></div>",
    )


def web_card(title: String, body: String, wide: Bool = False) -> String:
    """Return a part of a page with a title.

    Args:
        title: The title.
        body: The HTML of the part.
        wide: True to fill the width of the page.

    Returns:
        The HTML.
    """
    return String(
        '<section class="card',
        " wide" if wide else "",
        '"><h2>',
        html_escape(title),
        "</h2>",
        body,
        "</section>",
    )


comptime _STYLE = """
:root{color-scheme:light dark;--page:#f6f6f4;--surface:#fff;--ink:#191919;
--soft:#666;--grid:#e6e6e6;--s1:#257de0;--s2:#f47230;--s3:#00b894;
--good:#0aac23;--warning:#fbb315;--serious:#f18a59;--critical:#dc3c3d}
@media(prefers-color-scheme:dark){:root{--page:#111;--surface:#191919;
--ink:#efefef;--soft:#9c9c9c;--grid:#303030;--s1:#338ced;--s2:#e76624;
--s3:#00a888}}
*{box-sizing:border-box}
body{margin:0;background:var(--page);color:var(--ink);line-height:1.5;
font:16px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{max-width:1080px;margin:0 auto;padding:24px 16px 48px}
h1{font-size:28px;line-height:1.2;margin:0 0 4px}
h2{font-size:18px;margin:0 0 12px}h3{font-size:16px;margin:16px 0 4px}
p{margin:0 0 10px;max-width:70ch}.soft,.note,.unit{color:var(--soft)}
.note,.unit{font-size:13px;font-weight:400}
.grid-of{display:grid;gap:16px;margin-top:16px;
grid-template-columns:repeat(2,minmax(0,1fr))}
.tiles{display:grid;gap:12px;margin-top:16px;
grid-template-columns:repeat(auto-fit,minmax(200px,1fr))}
.card,.tile{background:var(--surface);border:1px solid var(--grid);
border-radius:12px;padding:16px;min-width:0}
.wide{grid-column:1/-1}
@media(max-width:760px){.grid-of{grid-template-columns:minmax(0,1fr)}}
.label{font-size:14px;color:var(--soft)}
.value{font-size:28px;font-weight:600;line-height:1.25}
.badge{display:inline-flex;align-items:center;gap:6px;font-size:13px;
font-weight:600;margin:2px 8px 2px 0}
.badge i{width:10px;height:10px;border-radius:50%;background:var(--soft)}
.badge.good i{background:var(--good)}
.badge.warning i{background:var(--warning);border-radius:2px}
.badge.serious i{background:var(--serious);border-radius:0;
transform:rotate(45deg)}
.badge.critical i{background:var(--critical);border-radius:0;
clip-path:polygon(50% 0,100% 100%,0 100%);height:12px;width:12px}
.chart{margin:0}.chart+.chart{margin-top:20px}
figcaption{font-weight:600;font-size:15px;margin-bottom:6px}
svg{display:block;width:100%;max-width:640px;height:auto;overflow:visible}
.grid{stroke:var(--grid);stroke-width:1}
.limit{stroke:var(--soft);stroke-width:1.5;stroke-dasharray:6 4}
.tick{fill:var(--soft);font-size:11px;font-variant-numeric:tabular-nums}
.end{fill:var(--ink);font-size:12px;font-weight:600}
.l1,.l2,.l3{fill:none;stroke-width:2;stroke-linejoin:round;
stroke-linecap:round}
.l1{stroke:var(--s1)}.l2{stroke:var(--s2)}.l3{stroke:var(--s3)}
circle{stroke:var(--surface);stroke-width:2}
.d1{fill:var(--s1)}.d2{fill:var(--s2)}.d3{fill:var(--s3)}
.cross{stroke:var(--soft);stroke-width:1;visibility:hidden}
.target{fill:transparent;outline:none}
.legend{display:flex;flex-wrap:wrap;gap:4px 16px;font-size:13px;
color:var(--soft);margin-bottom:4px}
.legend i{display:inline-block;margin-right:6px;vertical-align:middle}
i.line{width:16px;height:2px}i.dot{width:8px;height:8px;border-radius:50%}
.s1{background:var(--s1)}.s2{background:var(--s2)}.s3{background:var(--s3)}
.bars{display:grid;grid-template-columns:minmax(90px,38%) 1fr;gap:8px 12px;
align-items:center;font-size:14px}
.bar{display:flex;align-items:center;gap:8px;min-height:24px}
.bar i{height:16px;min-width:2px;background:var(--s1);
border-radius:0 4px 4px 0}
.bar:hover i,.bar:focus i{filter:brightness(1.12)}
.bar b{font-weight:600;font-variant-numeric:tabular-nums}
.scroll{overflow-x:auto}
table{border-collapse:collapse;font-size:14px;width:100%}
th,td{text-align:left;padding:6px 12px 6px 0;vertical-align:top;
border-bottom:1px solid var(--grid)}
th{font-weight:600;color:var(--soft)}td{font-variant-numeric:tabular-nums}
details{margin-top:8px;font-size:14px}summary{cursor:pointer;
color:var(--soft)}
ol,ul{margin:0;padding-left:22px}li{margin-bottom:10px}
.tip{position:fixed;z-index:9;pointer-events:none;background:var(--surface);
color:var(--ink);border:1px solid var(--grid);border-radius:8px;
padding:8px 10px;font-size:13px;box-shadow:0 4px 16px rgba(0,0,0,.18);
max-width:260px}
.tip i{display:inline-block;width:12px;height:2px;margin-right:6px;
vertical-align:middle}.tip span{color:var(--soft)}
@media print{.tip,details{display:none}}
"""

# The pointer writes texts with `textContent`, so a name cannot add a tag.
comptime _SCRIPT = """
(function(){
var tip=document.createElement('div');tip.className='tip';tip.hidden=true;
document.body.appendChild(tip);
function line(text,first){
 var row=document.createElement('div'),part=text.split('\\t');
 if(first){row.textContent=text;return row}
 var key=document.createElement('i');key.className='s'+part[0];
 var value=document.createElement('b');value.textContent=part[1];
 var name=document.createElement('span');name.textContent=' '+part[2];
 row.append(key,value,name);return row}
function cross(mark,on){
 var svg=mark.ownerSVGElement;if(!svg)return;
 var at=svg.querySelector('.cross');
 at.setAttribute('x1',mark.dataset.x);at.setAttribute('x2',mark.dataset.x);
 at.style.visibility=on?'visible':'hidden'}
function show(event){
 var mark=event.currentTarget;tip.textContent='';
 mark.dataset.tip.split('\\n').forEach(function(text,k){
  tip.appendChild(line(text,k===0))});
 tip.hidden=false;cross(mark,true);
 var box=mark.getBoundingClientRect();
 var x=event.clientX||box.left+box.width/2,y=event.clientY||box.top;
 var w=tip.offsetWidth,h=tip.offsetHeight;
 tip.style.left=Math.max(8,Math.min(x+14,innerWidth-w-8))+'px';
 tip.style.top=Math.max(8,y-h-14)+'px'}
function hide(event){tip.hidden=true;cross(event.currentTarget,false)}
document.querySelectorAll('[data-tip]').forEach(function(mark){
 mark.addEventListener('pointermove',show);
 mark.addEventListener('pointerleave',hide);
 mark.addEventListener('focus',show);mark.addEventListener('blur',hide)})
})();
"""


def web_page(title: String, body: String) -> String:
    """Return a page that needs no other file.

    Args:
        title: The title of the page.
        body: The HTML of the page.

    Returns:
        The text of an HTML file.
    """
    return String(
        '<!DOCTYPE html>\n<html lang="en"><head><meta charset="utf-8">',
        '<meta name="viewport" content="width=device-width,initial-scale=1">',
        '<meta name="robots" content="noindex">',
        "<title>",
        html_escape(title),
        "</title><style>",
        materialize[_STYLE](),
        "</style></head><body><main>",
        body,
        "</main><script>",
        materialize[_SCRIPT](),
        "</script></body></html>\n",
    )
