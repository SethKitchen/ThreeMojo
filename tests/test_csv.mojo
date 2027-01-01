# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Tables of comma-separated values."""

from loaders.csv import CsvTable, csv_cell, parse_csv, read_csv
from std.testing import (
    TestSuite,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)


def test_a_table_has_named_columns() raises:
    var table = parse_csv("Date,Food , amount\n2026-03-01, egg ,2\n\nx,,\n")
    assert_equal(len(table), 2)
    assert_equal(table.column("date"), 0)
    assert_equal(table.column("FOOD"), 1)
    assert_false(table.find_column("unit"))
    assert_equal(table.cell(0, 1), "egg")
    assert_equal(table.number(0, 2).value(), 2)
    assert_false(table.number(1, 2))
    assert_equal(table.lines[1], 4)
    with assert_raises(contains="no column with the name unit"):
        _ = table.column("unit")


def test_quotes_hold_commas_quotes_and_lines() raises:
    # RFC 4180, section 2, rules 5 to 7, with CRLF and no last line end.
    var text = (
        'a,b,c\r\n"aaa","b\r\nbb", "c,""c""" \r\n"zzz"\t,yyy,xxx\r\n"",1,2'
    )
    var table = parse_csv(text)
    assert_equal(len(table), 3)
    assert_equal(table.cell(0, 1), "b\r\nbb")
    assert_equal(table.cell(0, 2), 'c,"c"')
    assert_equal(table.cell(1, 0), "zzz")
    assert_equal(table.lines[1], 4)
    assert_equal(table.cell(2, 0), "")


def test_short_rows_comments_and_a_mark() raises:
    var table = parse_csv(
        "\ufeff# about the file\n#\na,b\n1\n# no row\n2,3\n#", comments=True
    )
    assert_equal(len(table), 2)
    assert_equal(table.cell(0, 1), "")
    assert_equal(table.number(1, 1).value(), 3)
    assert_equal(table.lines[0], 4)
    assert_equal(len(parse_csv("a\n#1\n")), 1)


def test_a_file_can_end_anywhere() raises:
    for text in ['a,b\n1,"2"', "a,b\n1,2 ", "a,b\r1,2\r", "a,b\n1,2"]:
        var table = parse_csv(text)
        assert_equal(len(table), 1)
        assert_equal(table.cell(0, 1), "2")
    for text in ["a,b\n1,", "a,b\n1, ", "a,b\n1"]:
        assert_equal(parse_csv(text).cell(0, 1), "")


def test_numbers_are_decimal() raises:
    var table = parse_csv("v\n-1.5\n+2e-1\n1E3\n")
    assert_equal(table.number(0, 0).value(), -1.5)
    assert_equal(table.number(1, 0).value(), 0.2)
    assert_equal(table.number(2, 0).value(), 1000)
    for bad in ["nan", "inf", "1_000", "12 g", "1e999", "--1", "e", "0x1f"]:
        var wrong = parse_csv(String("mass\n\n", bad))
        with assert_raises(contains="Line 3: mass must be a number"):
            _ = wrong.number(0, 0)


def test_files_that_are_not_tables() raises:
    for text in ["", "\n\r\n", "# only\n"]:
        with assert_raises(contains="needs a row with the names"):
            _ = parse_csv(text, comments=True)
    with assert_raises(contains="needs a row with the names"):
        _ = CsvTable([])
    with assert_raises(contains="column 2"):
        _ = parse_csv("a,,b\n")
    with assert_raises(contains="Two CSV columns"):
        _ = parse_csv("a,A\n")
    with assert_raises(contains="Line 3 has 3 cells for 2 names"):
        _ = parse_csv("a,b\n1,2\n1,2,3\n")
    with assert_raises(contains="Line 2: a quote has no end"):
        _ = parse_csv('a\n"1\n2')
    with assert_raises(contains="Line 2: text after"):
        _ = parse_csv('a\n"1"2\n')
    var table = parse_csv("a\n1\n")
    for bad in [-1, 1]:
        with assert_raises(contains="no row"):
            _ = table.cell(bad, 0)
        with assert_raises(contains="no column"):
            _ = table.cell(0, bad)


def test_a_cell_reads_back() raises:
    assert_equal(csv_cell("plain text"), "plain text")
    assert_equal(csv_cell(""), "")
    for text in ["a,b", 'say "x"', "two\nlines", "a\rb", " a", "a\t", "#1"]:
        var written = csv_cell(text)
        assert_true(written.startswith('"'))
        var table = parse_csv(String("v,w\n", written, ",1\n"), comments=True)
        assert_equal(table.cell(0, 0), text)


def test_a_file_error_names_the_file() raises:
    var table = read_csv("assets/nutrition/foods.csv")
    assert_true(len(table) > 7000)
    with assert_raises(contains="LICENSE: "):
        _ = read_csv("LICENSE")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
