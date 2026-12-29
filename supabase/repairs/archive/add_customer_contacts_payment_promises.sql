CREATE TABLE public.customer_contacts (
  id uuid not null default gen_random_uuid(),
  tenant_id uuid not null default get_current_tenant(),
  customer_id uuid not null,
  name text not null,
  role text,
  phone text,
  email text,
  is_primary boolean not null default false,
  created_by uuid default auth.uid(),
  created_at timestamp with time zone not null default now()
);

ALTER TABLE public.customer_contacts ADD CONSTRAINT customer_contacts_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES customers(id);

ALTER TABLE public.customer_contacts ADD CONSTRAINT customer_contacts_pkey PRIMARY KEY (id);

ALTER TABLE public.customer_contacts ADD CONSTRAINT customer_contacts_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES tenants(id);

CREATE INDEX customer_contacts_customer_idx ON public.customer_contacts USING btree (customer_id);

CREATE INDEX customer_contacts_tenant_customer_idx ON public.customer_contacts USING btree (tenant_id, customer_id);

CREATE TABLE public.payment_promises (
  id uuid not null default gen_random_uuid(),
  tenant_id uuid not null default get_current_tenant(),
  customer_id uuid not null,
  invoice_id uuid,
  promised_date date not null,
  amount numeric(14,2) not null,
  status text not null default 'pending'::text,
  notes text,
  created_by uuid default auth.uid(),
  created_at timestamp with time zone not null default now()
);

ALTER TABLE public.payment_promises ADD CONSTRAINT payment_promises_amount_check CHECK ((amount > (0)::numeric));

ALTER TABLE public.payment_promises ADD CONSTRAINT payment_promises_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES customers(id);

ALTER TABLE public.payment_promises ADD CONSTRAINT payment_promises_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES invoices(id);

ALTER TABLE public.payment_promises ADD CONSTRAINT payment_promises_pkey PRIMARY KEY (id);

ALTER TABLE public.payment_promises ADD CONSTRAINT payment_promises_status_check CHECK ((status = ANY (ARRAY['pending'::text, 'kept'::text, 'broken'::text, 'cancelled'::text])));

ALTER TABLE public.payment_promises ADD CONSTRAINT payment_promises_tenant_id_fkey FOREIGN KEY (tenant_id) REFERENCES tenants(id);

CREATE INDEX payment_promises_customer_idx ON public.payment_promises USING btree (customer_id);

CREATE INDEX payment_promises_invoice_idx ON public.payment_promises USING btree (invoice_id);

CREATE INDEX payment_promises_tenant_customer_idx ON public.payment_promises USING btree (tenant_id, customer_id, created_at DESC);
