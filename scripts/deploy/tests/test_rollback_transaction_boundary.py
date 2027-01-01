import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[3]
PARSER_PATH = ROOT / "scripts/deploy/rollback_transaction_boundary.py"
spec = importlib.util.spec_from_file_location("rollback_transaction_boundary", PARSER_PATH)
parser = importlib.util.module_from_spec(spec)
assert spec and spec.loader
spec.loader.exec_module(parser)


class RollbackBoundaryTests(unittest.TestCase):
    def test_seven_existing_wrapped_rollbacks_do_not_false_fail(self):
        names = [
            "20261209142300_invoice_paid_amount_single_writer.rollback.sql",
            "20261209144000_cash_movement_from_expense_approval.rollback.sql",
            "20261209145000_invoice_approve_permission_guard.rollback.sql",
            "20261216120000_fiscal_periods_ensure_current_2027_2028.rollback.sql",
            "20261228181000_33_stock_guard_rollback.sql",
            "20261230110000_post_goods_receipt_posting_log_status.rollback.sql",
            "20261228200000_hdate_b_rollback.sql",
        ]
        for name in names:
            with self.subTest(file=name):
                text = (ROOT / "supabase/rollbacks" / name).read_text(encoding="utf-8")
                self.assertTrue(parser.has_outer_transaction(text))

    def test_three_pr104_lowercase_wrappers_are_recognized(self):
        names = [
            "20261205000600_document_numbering_counters.rollback.sql",
            "20261205000700_document_numbering_triggers.rollback.sql",
            "20261205000800_doc_number_uniqueness_per_tenant.rollback.sql",
        ]
        for name in names:
            with self.subTest(file=name):
                text = (ROOT / "supabase/rollbacks" / name).read_text(encoding="utf-8")
                self.assertTrue(parser.has_outer_transaction(text))

    def test_comments_blank_lines_and_psql_meta_commands_are_ignored(self):
        text = """-- heading comment

\\set ON_ERROR_STOP on
/* leading block
   comment */
 begin
 ; -- opening wrapper
SELECT 'literal -- not a comment';
\\echo after query
COMMIT ;
-- final comment
"""
        self.assertTrue(parser.has_outer_transaction(text))

    def test_synthetic_wrapper_ignores_trailing_psql_and_comment_lines(self):
        text = """/* prefix comment */
\\set ON_ERROR_STOP on
BEGIN;
SELECT 1;
COMMIT;
\\echo finished
-- trailing SQL comment
"""
        self.assertTrue(parser.has_outer_transaction(text))

    def test_boundary_words_in_comments_and_strings_do_not_make_a_wrapper(self):
        text = """-- BEGIN;
SELECT 'COMMIT;';
\\echo COMMIT;
"""
        self.assertFalse(parser.has_outer_transaction(text))

    def test_commit_only_synthetic_file_is_not_wrapped(self):
        self.assertFalse(parser.has_outer_transaction("-- legacy file\nCOMMIT;\n"))

    def test_final_rollback_is_accepted(self):
        self.assertTrue(parser.has_outer_transaction("BEGIN;\nSELECT 1;\nROLLBACK;\n"))

    def test_begin_without_final_boundary_is_not_wrapped(self):
        self.assertFalse(parser.has_outer_transaction("BEGIN;\nSELECT 1;\n"))

    def test_interior_or_additional_transaction_controls_are_rejected(self):
        invalid = {
            "interior COMMIT followed by another COMMIT": "BEGIN; SELECT 1; COMMIT; SELECT 2; COMMIT;",
            "additional BEGIN": "BEGIN; SELECT 1; BEGIN; SELECT 2; COMMIT;",
            "SAVEPOINT": "BEGIN; SAVEPOINT inner; SELECT 1; COMMIT;",
            "RELEASE": "BEGIN; SAVEPOINT inner; RELEASE inner; COMMIT;",
            "ROLLBACK TO": "BEGIN; SAVEPOINT inner; ROLLBACK TO inner; COMMIT;",
        }
        for label, text in invalid.items():
            with self.subTest(control=label):
                self.assertFalse(parser.has_outer_transaction(text))

    def test_transaction_words_inside_dollar_quoted_body_are_ignored(self):
        text = """BEGIN;
CREATE FUNCTION public.wrapper_test() RETURNS void LANGUAGE plpgsql AS $body$
BEGIN;
  PERFORM 1;
  COMMIT;
END;
$body$;
COMMIT;
"""
        self.assertTrue(parser.has_outer_transaction(text))


if __name__ == "__main__":
    unittest.main()
