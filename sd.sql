select now() at time zone 'Africa/Cairo' t;
begin;
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare q0 numeric; q1 numeric; c0 int; c1 int; r text; qq0 numeric; qq1 numeric; begin
 select coalesce(sum(quantity),0),count(*) into q0,c0 from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b';
 begin perform save_invoice_with_items('e1e3047f-a687-4d34-b3bf-ef9106c9289b','{"notes":"x"}'::jsonb, jsonb_build_array(jsonb_build_object('product_id',(select product_id from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b' limit 1),'quantity',999,'unit_price',1,'total_price',999,'discount_percentage',0))); r:='NO_ERROR'; exception when others then r:=sqlstate||':'||left(sqlerrm,60); end;
 reset role; select coalesce(sum(quantity),0),count(*) into q1,c1 from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b';
 raise notice 'admin save_invoice_with_items(posted-journal invoice): result=% qty %->% lines %->%',r,q0,q1,c0,c1;
end $$;
rollback;
begin;
select set_config('request.jwt.claims','{"sub":"f8460ec5-42df-4b3e-822c-7e1acb9e1be2","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare q0 numeric; q1 numeric; r text; begin
 select coalesce(sum(quantity),0) into q0 from quote_items where quote_id='68e218e4-8bf0-4b4a-9802-23914d14a0fe';
 begin perform save_quotation_with_items('68e218e4-8bf0-4b4a-9802-23914d14a0fe','{"notes":"x"}'::jsonb, jsonb_build_array(jsonb_build_object('product_id',(select product_id from quote_items where quote_id='68e218e4-8bf0-4b4a-9802-23914d14a0fe' limit 1),'quantity',999,'unit_price',1,'total_price',999,'discount_percentage',0))); r:='NO_ERROR'; exception when others then r:=sqlstate||':'||left(sqlerrm,60); end;
 reset role; select coalesce(sum(quantity),0) into q1 from quote_items where quote_id='68e218e4-8bf0-4b4a-9802-23914d14a0fe';
 raise notice 'admin save_quotation_with_items(converted): result=% qty %->%',r,q0,q1;
end $$;
rollback;
begin;
select set_config('request.jwt.claims','{"sub":"342bf2d6-cc17-4fec-b27f-e83c767912ea","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare q0 numeric; q1 numeric; c0 int; c1 int; r text; qq0 numeric; qq1 numeric; begin
 select coalesce(sum(quantity),0),count(*) into q0,c0 from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b';
 begin perform save_invoice_with_items('e1e3047f-a687-4d34-b3bf-ef9106c9289b','{"notes":"x"}'::jsonb, jsonb_build_array(jsonb_build_object('product_id',(select product_id from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b' limit 1),'quantity',999,'unit_price',1,'total_price',999,'discount_percentage',0))); r:='NO_ERROR'; exception when others then r:=sqlstate||':'||left(sqlerrm,60); end;
 reset role; select coalesce(sum(quantity),0),count(*) into q1,c1 from invoice_items where invoice_id='e1e3047f-a687-4d34-b3bf-ef9106c9289b';
 raise notice 'sales save_invoice_with_items(posted-journal invoice): result=% qty %->% lines %->%',r,q0,q1,c0,c1;
end $$;
rollback;
begin;
select set_config('request.jwt.claims','{"sub":"342bf2d6-cc17-4fec-b27f-e83c767912ea","role":"authenticated"}',true) \gset x
set local role authenticated;
do $$ declare q0 numeric; q1 numeric; r text; begin
 select coalesce(sum(quantity),0) into q0 from quote_items where quote_id='68e218e4-8bf0-4b4a-9802-23914d14a0fe';
 begin perform save_quotation_with_items('68e218e4-8bf0-4b4a-9802-23914d14a0fe','{"notes":"x"}'::jsonb, jsonb_build_array(jsonb_build_object('product_id',(select product_id from quote_items where quote_id='68e218e4-8bf0-4b4a-9802-23914d14a0fe' limit 1),'quantity',999,'unit_price',1,'total_price',999,'discount_percentage',0))); r:='NO_ERROR'; exception when others then r:=sqlstate||':'||left(sqlerrm,60); end;
 reset role; select coalesce(sum(quantity),0) into q1 from quote_items where quote_id='68e218e4-8bf0-4b4a-9802-23914d14a0fe';
 raise notice 'sales save_quotation_with_items(converted): result=% qty %->%',r,q0,q1;
end $$;
rollback;
