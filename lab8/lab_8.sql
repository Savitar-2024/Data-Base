create schema if not exists lab8_test;

create table if not exists lab8_test.broker_wallet_real (
    like public.broker_wallet including all
);

insert into lab8_test.broker_wallet_real (
    wallet_id,
    broker_contract_id,
    balance,
    profit_loss,
    currency,
    status
)
overriding system value
select
    wallet_id,
    broker_contract_id,
    balance,
    profit_loss,
    currency,
    status
from public.broker_wallet
order by wallet_id
limit 1
on conflict (wallet_id) do nothing;




insert into lab8_test.broker_wallet_real (
    wallet_id,
    broker_contract_id,
    balance,
    profit_loss,
    currency,
    status
)
overriding system value
select
    wallet_id,
    broker_contract_id,
    balance,
    profit_loss,
    currency,
    status
from public.broker_wallet
where wallet_id <> 1
order by wallet_id
limit 1
on conflict (wallet_id) do nothing;



create table if not exists lab8_test.withdrawal_log (
    withdrawal_id bigint generated always as identity primary key,
    wallet_id bigint not null
        references lab8_test.broker_wallet_real(wallet_id),
    amount numeric not null check (amount > 0),
    created_at timestamp not null default current_timestamp
);









create or replace function lab8_test.withdraw_naive(
    p_wallet_id bigint,
    p_amount numeric
)
returns boolean
language plpgsql
as $$
declare
    v_balance numeric;
begin
    if p_amount is null or p_amount <= 0 then
        raise exception 'invalid withdrawal amount';
    end if;

    select balance
    into v_balance
    from lab8_test.broker_wallet_real
    where wallet_id = p_wallet_id;

    if not found then
        raise exception 'wallet not found';
    end if;

    if v_balance is null or v_balance < p_amount then
        return false;
    end if;

    update lab8_test.broker_wallet_real
    set balance = v_balance - p_amount
    where wallet_id = p_wallet_id;

    insert into lab8_test.withdrawal_log (wallet_id, amount)
    values (p_wallet_id, p_amount);

    return true;
end;
$$;







create or replace function lab8_test.withdraw_locked(
    p_wallet_id bigint,
    p_amount numeric
)
returns boolean
language plpgsql
as $$
declare
    v_balance numeric;
begin
    if p_amount is null or p_amount <= 0 then
        raise exception 'invalid withdrawal amount';
    end if;

    select balance
    into v_balance
    from lab8_test.broker_wallet_real
    where wallet_id = p_wallet_id
    for update;

    if not found then
        raise exception 'wallet not found';
    end if;

    if v_balance is null or v_balance < p_amount then
        return false;
    end if;

    update lab8_test.broker_wallet_real
    set balance = v_balance - p_amount
    where wallet_id = p_wallet_id;

    insert into lab8_test.withdrawal_log (wallet_id, amount)
    values (p_wallet_id, p_amount);

    return true;
end;
$$;





create or replace function lab8_test.withdraw_atomic(
    p_wallet_id bigint,
    p_amount numeric
)
returns boolean
language plpgsql
as $$
declare
    v_new_balance numeric;
begin
    if p_amount is null or p_amount <= 0 then
        raise exception 'invalid withdrawal amount';
    end if;

    update lab8_test.broker_wallet_real
    set balance = balance - p_amount
    where wallet_id = p_wallet_id
        and balance >= p_amount
    returning balance into v_new_balance;

    if v_new_balance is null then
        if not exists (
            select 1
            from lab8_test.broker_wallet_real
            where wallet_id = p_wallet_id
        ) then
            raise exception 'wallet not found';
        end if;

        return false;
    end if;

    insert into lab8_test.withdrawal_log (wallet_id, amount)
    values (p_wallet_id, p_amount);

    return true;
end;
$$;














select *
from lab8_test.broker_wallet_real;

select *
from lab8_test.withdrawal_log;

select sum(amount) as total_withdrawal
from lab8_test.withdrawal_log
group by (wallet_id);




begin;

delete from lab8_test.withdrawal_log;

update lab8_test.broker_wallet_real
set balance = 1000
where wallet_id >= 1;

commit;


