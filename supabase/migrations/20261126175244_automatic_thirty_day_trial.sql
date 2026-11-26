-- New farms only. Existing subscriptions and payment history remain unchanged.
begin;
create or replace function private.mg_subscription_on_farm()
returns trigger language plpgsql security definer set search_path='' as $$
begin
 insert into public.farm_subscriptions(farm_id,plan,status,billing_period,expires_at)
 values(new.id,'complete','trial','monthly',now()+interval '30 days');
 return new;
end;
$$;
-- Only the existing farm INSERT trigger invokes this function.
revoke all on function private.mg_subscription_on_farm() from public,anon,authenticated;
commit;
