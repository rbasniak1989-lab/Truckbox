"""Regressões do orçamento de referência. Executar com python3 docs/audit/lab/test_budget_brl.py."""
import json
import unittest

from budget_brl import HERE, cost, evaluate, five_options, increment, quote


class BudgetTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.p = json.loads((HERE / "budget-inputs.json").read_text())

    def test_charges_over_the_allowance_in_whole_blocks(self):
        self.assertEqual(increment(2_000_000, 2_000_000, 1_000_000, 2), 0)
        self.assertEqual(increment(2_000_001, 2_000_000, 1_000_000, 2), 2)
        self.assertEqual(increment(3_000_001, 2_000_000, 1_000_000, 2), 4)

    def test_normal_five_includes_shared_load_and_fifth_vehicle(self):
        row = evaluate(5, "B", "normal", 6, self.p)
        self.assertEqual(row["total_brl"], 249.04)
        self.assertEqual(row["margem_teto_frota_brl"], 100.96)
        self.assertEqual(row["pressao_ca_compartilhada_brl"], 0.88)
        self.assertEqual(row["marginal_brl"], 5.82)
        self.assertEqual(evaluate(1, "B", "normal", 6, self.p)["faixa"], "excede")

    def test_backfill_and_external_copy_are_budgeted(self):
        _, _, w = quote(5, "B", "pico", self.p)
        self.assertEqual(w["overdue"], 43_200)
        self.assertEqual(w["replay_posts"], 3240)
        self.assertGreater(w["archive"], w["objects"])
        self.assertGreater(w["receipts"], 2.6)

    def test_compound_month_can_cross_cap(self):
        p = {**self.p, "tax": 0.15, "spread": 0.05}
        self.assertEqual(evaluate(5, "B", "recuperacao", 6.50, p)["total_brl"], 349.88)
        self.assertEqual(evaluate(5, "B", "pico_e_desastre", 6.50, p)["total_brl"], 376.87)
        self.assertEqual(evaluate(5, "C", "pico_e_desastre", 6.50, p)["total_brl"], 327.63)

    def test_brl_not_converted_and_here_minimum_is_included(self):
        usd, brl, _ = quote(5, "C", "normal", {**self.p, "here_monthly_min_usd": 20})
        self.assertEqual(usd["here"], 20)
        self.assertEqual(brl["nos_replicados"], 159.8)
        self.assertEqual(cost({}, {"host": 200}, 6.5, self.p), 210)
        variants = {(v["variante"], v["perfil"]): v for v in five_options(self.p)}
        self.assertEqual(variants["C se renovação for garantida","normal"]["normal_brl"], 223.67)


if __name__ == "__main__":
    unittest.main()
