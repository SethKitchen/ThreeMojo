# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Reports as one HTML file."""

from extensions.visual.web_report import (
    STATUS_CRITICAL,
    STATUS_GOOD,
    WEB_STATUSES,
    WebBar,
    WebChart,
    WebStatus,
    html_escape,
    web_badge,
    web_bars,
    web_card,
    web_number,
    web_page,
    web_table,
    web_tile,
)
from std.math import inf, nan
from std.testing import (
    TestSuite,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)

comptime GAP = nan[DType.float64]()


def _chart(count: Int) raises -> WebChart:
    """Return a chart of some days."""
    var places = List[Float64]()
    var names = List[String]()
    for k in range(count):
        places.append(Float64(k))
        names.append(String("Day ", k + 1))
    return WebChart("Pressure <home>", "mmHg", 1, places^, names^)


def test_texts_cannot_add_a_tag() raises:
    assert_equal(
        html_escape("<b a=\"1\" c='2'>&"),
        "&lt;b a=&quot;1&quot; c=&#39;2&#39;&gt;&amp;",
    )
    var bad = String("<script>x</script>")
    var rows: List[List[String]] = [[bad]]
    var bars: List[WebBar] = [WebBar(bad, 1, bad)]
    var chart = WebChart(bad, bad, 0, [1.0], [bad])
    chart.add_series(bad, [1.0], True)
    chart.add_series(bad, [2.0], False)
    chart.add_limit(bad, 3)
    for html in [
        web_table([bad], rows),
        web_bars(bad, bad, 0, bars),
        web_badge(STATUS_GOOD, bad),
        web_tile(bad, bad, bad, STATUS_GOOD, bad),
        web_card(bad, ""),
        chart.html(),
    ]:
        assert_false("<script" in html)
        assert_true("&lt;script&gt;" in html)
    assert_equal(web_page(bad, "").count("<script>"), 1)


def test_numbers_for_a_reader() raises:
    for row in [
        (0.0, 0, "0"),
        (999.6, 0, "1,000"),
        (1234567.891, 2, "1,234,567.89"),
        (-1234.0, 0, "-1,234"),
        (-0.5, 1, "-0.5"),
        (123.0, 0, "123"),
    ]:
        assert_equal(web_number(row[0], row[1]), row[2])
    for bad in [GAP, inf[DType.float64](), -1e15]:
        with assert_raises(contains="finite and below"):
            _ = web_number(bad)
    for bad in [-1, 7]:
        with assert_raises(contains="from 0 to 6 decimals"):
            _ = web_number(1, bad)


def test_a_chart_has_lines_dots_limits_and_a_table() raises:
    var chart = _chart(5)
    chart.add_series("Upper", [130, 140, GAP, 135, 120], True)
    chart.add_series("Lower", [80, GAP, 90, 85, GAP], False)
    chart.add_limit("Goal", 130)
    var html = chart.html()
    # The axis runs from 80 to 140 in steps of 20, over 190 pixels.
    for tick in ["80", "100", "120", "140"]:
        assert_true(String('">', tick, "</text>") in html)
    assert_false('">160</text>' in html)
    # A line joins its values over a gap.
    assert_true('<path class="l1" d="M44.0 45.7L135.5 14.0L' in html)
    assert_equal(html.count('class="d2"'), 3)
    assert_equal(html.count('class="d1"'), 1)
    assert_true('class="limit"' in html and "Goal 130.0</text>" in html)
    assert_equal(html.count('class="target"'), 5)
    assert_true('data-tip="Day 2\n1\t140.0 mmHg\tUpper"' in html)
    assert_true("<td>Day 3</td><td></td><td>90.0</td>" in html)
    assert_true('class="legend"' in html)
    # One series needs no legend. Its last value is beside its end.
    var one = _chart(2)
    one.add_series("Upper", [130, GAP], True)
    var alone = one.html()
    assert_false('class="legend"' in alone)
    assert_true('<text class="end" x="52.0"' in alone)


def test_charts_of_few_places_and_equal_values() raises:
    var single = _chart(1)
    single.add_series("Upper", [0], False)
    var html = single.html()
    assert_true('cx="227.0" cy="109.0"' in html)
    assert_true('<rect class="target" tabindex="0" x="44.0"' in html)
    var flat = _chart(2)
    flat.add_series("Upper", [100, 100], True)
    assert_true('">105</text>' in flat.html())
    # Names keep their distance: 40 places give four of them.
    var many = _chart(40)
    many.add_series("Upper", List[Float64](length=40, fill=1.5), True)
    assert_equal(many.html().count('text-anchor="middle"'), 4)
    var close = WebChart("t", "u", 0, [0.0, 0.1, 9.0], ["a", "b", "c"])
    close.add_series("Upper", [1, 2, 3], True)
    assert_equal(close.html().count('text-anchor="middle"'), 2)


def test_charts_refuse_what_they_cannot_draw() raises:
    with assert_raises(contains="a name for each place"):
        _ = WebChart("t", "u", 0, [], [])
    with assert_raises(contains="a name for each place"):
        _ = WebChart("t", "u", 0, [1.0], [])
    for bad in [1.0, 0.5, GAP]:
        with assert_raises(contains="must ascend"):
            _ = WebChart("t", "u", 0, [1.0, bad], ["a", "b"])
    with assert_raises(contains="decimals"):
        _ = WebChart("t", "u", 9, [1.0], ["a"])
    var chart = _chart(2)
    with assert_raises(contains="needs a series"):
        _ = chart.html()
    with assert_raises(contains="a value for each place"):
        chart.add_series("x", [1.0], True)
    with assert_raises(contains="that is a number"):
        chart.add_series("x", [GAP, GAP], True)
    with assert_raises(contains="finite"):
        chart.add_series("x", [1, inf[DType.float64]()], True)
    with assert_raises(contains="finite"):
        chart.add_limit("x", GAP)
    for _ in range(3):
        chart.add_series("x", [1.0, 2.0], True)
    with assert_raises(contains="at most 3"):
        chart.add_series("x", [1.0, 2.0], True)


def test_bars_start_at_zero() raises:
    var html = web_bars(
        "Sodium",
        "mg",
        0,
        [WebBar("Bread", 1000, "2 slices"), WebBar("Soup", 500, "")],
    )
    assert_true("width:80.0%" in html and "width:40.0%" in html)
    assert_true('data-tip="Bread\n1\t1,000 mg\t2 slices"' in html)
    assert_true("width:0.0%" in web_bars("t", "u", 0, [WebBar("x", 0, "")]))
    with assert_raises(contains="needs a bar"):
        _ = web_bars("t", "u", 0, [])
    for bad in [-1.0, GAP]:
        with assert_raises(contains="0 or more"):
            _ = web_bars("t", "u", 0, [WebBar("x", bad, "")])


def test_a_page_needs_no_other_file() raises:
    var rows: List[List[String]] = [["LDL", "120"]]
    var body = String(
        web_tile("LDL", "120 mg/dL", "goal 100", STATUS_CRITICAL, "high"),
        web_tile("Age", "40", ""),
        web_card("Values", web_table(["test", "value"], rows), wide=True),
    )
    var page = web_page("A & B", body)
    assert_true(page.startswith("<!DOCTYPE html>"))
    assert_true("<title>A &amp; B</title>" in page)
    assert_true('class="badge critical"' in page)
    assert_equal(page.count('class="badge'), 1)
    assert_true('class="card wide"' in page)
    for outside in ["http://", "https://", "url(", "@import", " src="]:
        assert_false(outside in page)
    for bad in [-1, WEB_STATUSES]:
        with assert_raises(contains="5 statuses"):
            _ = web_badge(WebStatus(bad), "x")
    with assert_raises(contains="a cell for each column"):
        _ = web_table(["a", "b"], rows=[["1"]])
    # A table can have no row, and no column.
    assert_true("<tbody></tbody>" in web_table(["a"], List[List[String]]()))
    assert_true("<tr></tr>" in web_table(List[String](), [List[String]()]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
