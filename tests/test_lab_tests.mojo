# Copyright (c) 2026 Seth Kitchen, PE
# SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
# Noncommercial use is free; commercial use requires a paid license.
# See LICENSE, LICENSE-COMMERCIAL.md and THIRD-PARTY-NOTICES.md.

"""Laboratory tests: names, units and the limits of the guidelines."""

from extensions.health.lab_tests import (
    LAB_ALBUMIN,
    LAB_CHOLESTEROL,
    LAB_CREATININE,
    LAB_FERRITIN,
    LAB_FILTRATION,
    LAB_GLUCOSE,
    LAB_HBA1C,
    LAB_HDL,
    LAB_LDL,
    LAB_LEVELS,
    LAB_POTASSIUM,
    LAB_SODIUM,
    LAB_TESTS,
    LAB_TRIGLYCERIDES,
    LAB_URATE,
    LAB_UREA,
    LAB_URGENT,
    LAB_USUAL,
    LAB_VISIT,
    LAB_VITAMIN_D,
    LAB_WATCH,
    LabLevel,
    LabTest,
    lab_facts,
    lab_finding,
    lab_level_name,
    lab_named,
    lab_value,
    ldl_goal,
)
from extensions.humanoid.sex import FEMALE, MALE, Sex
from extensions.nutrition.blood import LDL
from std.math import nan
from std.testing import (
    TestSuite,
    assert_almost_equal,
    assert_equal,
    assert_false,
    assert_raises,
    assert_true,
)


def test_names_on_reports() raises:
    for row in [
        ("LDL-C", LAB_LDL),
        ("LDL Cholesterol Calc", LAB_LDL),
        ("Cholesterol, Total", LAB_CHOLESTEROL),
        ("HDL", LAB_HDL),
        ("Triglycerides", LAB_TRIGLYCERIDES),
        ("Hemoglobin A1c", LAB_HBA1C),
        ("Glucose", LAB_GLUCOSE),
        ("Creatinine", LAB_CREATININE),
        ("eGFR", LAB_FILTRATION),
        ("Albumin/Creatinine Ratio", LAB_ALBUMIN),
        ("potassium", LAB_POTASSIUM),
        ("Sodium", LAB_SODIUM),
        ("BUN", LAB_UREA),
        ("Uric Acid", LAB_URATE),
        ("Ferritin", LAB_FERRITIN),
        ("Vitamin D, 25-Hydroxy", LAB_VITAMIN_D),
    ]:
        assert_equal(lab_named(row[0]).value().value, row[1].value)
    assert_false(lab_named("TSH"))
    # Each key is also a name.
    for k in range(LAB_TESTS):
        var facts = lab_facts(LabTest(k), FEMALE)
        assert_equal(lab_named(facts.key).value().value, k)
        assert_true(facts.least < facts.high)
        assert_true(facts.low < facts.most)
    assert_equal(lab_facts(LAB_LDL, MALE).marker.value().value, LDL.value)
    assert_false(lab_facts(LAB_POTASSIUM, MALE).marker)


def test_units_of_other_countries() raises:
    for row in [
        (LAB_CHOLESTEROL, 5.0, "mmol/L", 193.35),
        (LAB_LDL, 3.0, "mmol/L", 116.01),
        (LAB_HDL, 1.0, "mmol/L", 38.67),
        (LAB_TRIGLYCERIDES, 2.0, "mmol/L", 177.14),
        (LAB_GLUCOSE, 7.0, "mmol/L", 126.112),
        (LAB_UREA, 5.0, "mmol/L", 14.005),
        (LAB_CREATININE, 88.42, "umol/L", 1.0),
        (LAB_CREATININE, 88.42, "µmol/L", 1.0),
        (LAB_CREATININE, 88.42, "μmol/L", 1.0),
        (LAB_URATE, 297.4, "umol/L", 5.0),
        (LAB_ALBUMIN, 3.0, "mg/mmol", 26.52),
        (LAB_ALBUMIN, 30.0, "mcg/mg", 30.0),
        (LAB_ALBUMIN, 30.0, "mg/g creat", 30.0),
        (LAB_VITAMIN_D, 75.0, "nmol/L", 30.048),
        (LAB_POTASSIUM, 4.1, "mEq/L", 4.1),
        (LAB_SODIUM, 140.0, "mEq/L", 140.0),
        (LAB_FERRITIN, 90.0, "ug/L", 90.0),
        (LAB_FERRITIN, 90.0, "µg/L", 90.0),
        (LAB_FILTRATION, 88.0, "mL/min", 88.0),
        (LAB_LDL, 120.0, "MG/DL", 120.0),
        (LAB_LDL, 120.0, "", 120.0),
        (LAB_HBA1C, 5.5, "%", 5.5),
    ]:
        assert_almost_equal(
            lab_value(row[0], row[1], row[2]), row[3], atol=1e-2
        )
    # 48 mmol/mol is 6.5 percent, and 39 is 5.7 percent.
    assert_almost_equal(lab_value(LAB_HBA1C, 48, "mmol/mol"), 6.5, atol=0.05)
    assert_almost_equal(lab_value(LAB_HBA1C, 39, "mmol/mol"), 5.7, atol=0.05)
    for row in [
        (LAB_LDL, "g"),
        (LAB_LDL, "umol/L"),
        (LAB_HBA1C, "mmol/L"),
        (LAB_ALBUMIN, "mg"),
        (LAB_FERRITIN, "mg"),
        (LAB_FILTRATION, "mg"),
        (LAB_SODIUM, "mg"),
        (LAB_VITAMIN_D, "IU"),
    ]:
        with assert_raises(contains="must be"):
            _ = lab_value(row[0], 5, row[1])
    for value in [3.1, 9000.0, nan[DType.float64]()]:
        with assert_raises(contains="Check the unit"):
            _ = lab_value(LAB_LDL, value, "mg/dL")


def test_a_unit_of_salts_is_not_for_fat() raises:
    with assert_raises():
        _ = lab_value(LAB_LDL, 100, "mEq/L")


def test_limits_of_the_guidelines() raises:
    for row in [
        (LAB_LDL, 99.0, LAB_USUAL),
        (LAB_LDL, 130.0, LAB_WATCH),
        (LAB_LDL, 160.0, LAB_VISIT),
        (LAB_LDL, 190.0, LAB_VISIT),
        (LAB_TRIGLYCERIDES, 120.0, LAB_USUAL),
        (LAB_TRIGLYCERIDES, 180.0, LAB_WATCH),
        (LAB_TRIGLYCERIDES, 500.0, LAB_VISIT),
        (LAB_TRIGLYCERIDES, 1000.0, LAB_URGENT),
        (LAB_HBA1C, 5.6, LAB_USUAL),
        (LAB_HBA1C, 5.7, LAB_WATCH),
        (LAB_HBA1C, 6.5, LAB_VISIT),
        (LAB_GLUCOSE, 99.0, LAB_USUAL),
        (LAB_GLUCOSE, 100.0, LAB_WATCH),
        (LAB_GLUCOSE, 126.0, LAB_VISIT),
        (LAB_GLUCOSE, 65.0, LAB_WATCH),
        (LAB_FILTRATION, 59.9, LAB_VISIT),
        (LAB_FILTRATION, 95.0, LAB_USUAL),
        (LAB_ALBUMIN, 12.0, LAB_USUAL),
        (LAB_ALBUMIN, 30.0, LAB_VISIT),
        (LAB_POTASSIUM, 2.4, LAB_URGENT),
        (LAB_POTASSIUM, 3.4, LAB_VISIT),
        (LAB_POTASSIUM, 4.2, LAB_USUAL),
        (LAB_POTASSIUM, 5.2, LAB_WATCH),
        (LAB_POTASSIUM, 5.5, LAB_VISIT),
        (LAB_POTASSIUM, 6.0, LAB_URGENT),
        (LAB_SODIUM, 124.0, LAB_URGENT),
        (LAB_SODIUM, 129.0, LAB_VISIT),
        (LAB_SODIUM, 133.0, LAB_WATCH),
        (LAB_SODIUM, 140.0, LAB_USUAL),
        (LAB_HDL, 45.0, LAB_USUAL),
        (LAB_CHOLESTEROL, 230.0, LAB_WATCH),
    ]:
        var finding = lab_finding(row[0], row[1], MALE)
        assert_equal(finding.level.value, row[2].value)
        assert_equal(finding.note == "", row[2] == LAB_USUAL)
    assert_equal(lab_finding(LAB_HDL, 45, FEMALE).level.value, LAB_WATCH.value)
    # The range on the report comes before the usual one.
    assert_equal(
        lab_finding(LAB_FERRITIN, 20, MALE, 15.0, 200.0).level.value,
        LAB_USUAL.value,
    )
    assert_equal(
        lab_finding(LAB_FERRITIN, 250, MALE, high=200.0).level.value,
        LAB_WATCH.value,
    )
    assert_true(LAB_WATCH < LAB_VISIT)
    assert_equal(lab_level_name(LAB_VISIT), "see a physician")


def test_a_goal_of_ldl_follows_the_risk() raises:
    assert_false(ldl_goal(0.029))
    assert_equal(ldl_goal(0.03).value(), 100)
    assert_equal(ldl_goal(0.099).value(), 100)
    assert_equal(ldl_goal(0.1).value(), 70)
    for bad in [-0.1, 1.1, nan[DType.float64]()]:
        with assert_raises(contains="from 0 to 1"):
            _ = ldl_goal(bad)


def test_what_is_not_valid() raises:
    for bad in [-1, LAB_TESTS]:
        with assert_raises(contains="15 tests"):
            _ = lab_facts(LabTest(bad), MALE)
    with assert_raises(contains="sex is not valid"):
        _ = lab_facts(LAB_LDL, Sex(9))
    for bad in [-1, LAB_LEVELS]:
        with assert_raises(contains="4 levels"):
            _ = lab_level_name(LabLevel(bad))
    with assert_raises(contains="not possible"):
        _ = lab_finding(LAB_LDL, 0, MALE)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
