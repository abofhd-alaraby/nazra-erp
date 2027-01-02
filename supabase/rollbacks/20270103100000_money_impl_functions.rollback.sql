-- rollback: 20270103100000_money_impl_functions
drop function if exists public._money_impl_get_supplier_statement(uuid, date, date);
drop function if exists public._money_impl_get_supplier_health_score(uuid);
drop function if exists public._money_impl_get_supplier_financial_summary(uuid);
drop function if exists public._money_impl_get_supplier_chart_data(uuid);
drop function if exists public._money_impl_get_supplier_aging(uuid);
drop function if exists public._money_impl_get_ar_aging_mv();
drop function if exists public._money_impl_get_customer_balance_at(uuid, timestamptz);
drop function if exists public._money_impl_get_customer_stats();
