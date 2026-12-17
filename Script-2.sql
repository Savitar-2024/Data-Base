--1. Найти пользователей, у которых есть брокерский договор 
--и которые пополняли брокерский счет с дебетовой карты за последний месяц,
--но не совершали сделок с активами в течение этого времени. 
--Отчет представить в виде: 
--ФИО пользователя, номер брокерского договора, текущий остаторк, текущая прибыль, дата последнего пополнения, дата последней сделки.


select
    u.full_name,
    bc.contract_number,
    bw.balance,
    bw.profit_loss,
    max(bt.transaction_at) as last_deposit_at,
    (
        select max(t.transaction_at)
        from broker_transaction t
        where t.wallet_id = bw.wallet_id
          and t.status in ('success', 'executed')
    ) as last_trade_at

from app_user u

join broker_contract bc
    on bc.user_id = u.user_id

join broker_wallet bw
    on bw.broker_contract_id = bc.contract_id

join bank_transaction bt
    on bt.wallet_id = bw.wallet_id

join bank_card card
    on card.card_id = bt.card_id

where card.user_id = u.user_id
  and card.card_type = 'debit'
  and bt.direction = 'card_to_wallet'
  and bt.status in ('success', 'completed')
  and bt.transaction_at >= now() - interval '1 month'
  and bt.transaction_at <= now()

  and not exists (
      select 1
      from broker_transaction t
      join broker_wallet bw2
          on bw2.wallet_id = t.wallet_id
      join broker_contract bc2
          on bc2.contract_id = bw2.broker_contract_id
      where bc2.user_id = u.user_id
        and t.status in ('success', 'executed')
        and t.transaction_at >= now() - interval '1 month'
        and t.transaction_at <= now()
  )

group by
    u.user_id,
    bc.contract_id,
    bw.wallet_id;



--2. Определить топ-5 самых популярных активов (по количеству сделок) за текущий месяц, которые приобретались пользователями. 
--Отчет представить в виде: 
--название актива, его тип, количество сделок, количество проданных бумаг, процент популярности актива относительно предыдущего месяца.

with monthly_stats as (
    select
        bt.asset_id,

        count(*) filter (
            where bt.operation_type = 'buy'
              and bt.status in ('success', 'executed')
              and bt.transaction_at >=
                  date_trunc('month', current_date)
        ) as current_buys,

        count(*) filter (
            where bt.operation_type = 'buy'
              and bt.status in ('success', 'executed')
              and bt.transaction_at >=
                  date_trunc('month', current_date) - interval '1 month'
              and bt.transaction_at <
                  date_trunc('month', current_date)
        ) as previous_buys,

        coalesce(
            sum(bt.lot_count * coalesce(a.min_lot_size, 1)) filter (
                where bt.operation_type = 'sell'
                  and bt.status in ('success', 'executed')
                  and bt.transaction_at >=
                      date_trunc('month', current_date)
            ),
            0
        ) as sold_quantity

    from broker_transaction bt
    join asset a
        on a.asset_id = bt.asset_id

    where bt.transaction_at >=
        date_trunc('month', current_date) - interval '1 month'
      and bt.transaction_at <
        date_trunc('month', current_date) + interval '1 month'

    group by bt.asset_id
)

select
    a.asset_name,
    a.asset_type,
    ms.current_buys as deals_count,
    ms.sold_quantity,
    round(
        100.0 * ms.current_buys
        / nullif(ms.previous_buys, 0),
        2
    ) as popularity_percent_of_previous_month

from monthly_stats ms

join asset a
    on a.asset_id = ms.asset_id

where ms.current_buys > 0

order by
    ms.current_buys desc,
    a.asset_id

limit 5;


--3. Получить статистику по операциям с активами по месяцам за 2024 год. 
--Отчет представить в виде 12 строк с информацией для каждого месяца: название месяца, самая популярная акция по кол-ву проданных бумаг,
--самая популярная облигация по кол-ву проданных бумаг, самая популярная валюта, используемая в завершенных сделках,
--отношение общих покупок к продажам на всех биржах.

with months as (
    select generate_series(
        date '2024-01-01',
        date '2024-12-01',
        interval '1 month'
    )::date as month_start
),

deals as (
    select
        date_trunc('month', bt.transaction_at)::date as month_start,
        bt.operation_type,
        bt.lot_count,
        bt.calculated_value,
        bt.instrument_currency,
        a.asset_id,
        a.asset_name,
        a.asset_type,
        a.min_lot_size

    from broker_transaction bt

    join asset a
        on a.asset_id = bt.asset_id

    where bt.status in ('success', 'executed')
      and bt.transaction_at >= date '2024-01-01'
      and bt.transaction_at < date '2025-01-01'
),

sold_assets as (
    select
        month_start,
        asset_id,
        asset_name,
        asset_type,
        sum(lot_count * min_lot_size) as sold_quantity

    from deals

    where operation_type = 'sell'
      and asset_type in ('stock', 'bond')

    group by
        month_start,
        asset_id,
        asset_name,
        asset_type
),

asset_ranking as (
    select
        *,
        row_number() over (
            partition by month_start, asset_type
            order by sold_quantity desc, asset_id
        ) as rn
    from sold_assets
),

currency_stats as (
    select
        month_start,
        instrument_currency,
        count(*) as usage_count

    from deals

    group by month_start, instrument_currency
),

currency_ranking as (
    select
        *,
        row_number() over (
            partition by month_start
            order by usage_count desc, instrument_currency
        ) as rn
    from currency_stats
),

monthly_turnover as (
    select
        month_start,

        sum(calculated_value) filter (
            where operation_type = 'buy'
        ) as total_buys,

        sum(calculated_value) filter (
            where operation_type = 'sell'
        ) as total_sells

    from deals

    group by month_start
)

select
    to_char(m.month_start, 'TMMonth') as month_name,
    stock.asset_name as most_sold_stock,
    bond.asset_name as most_sold_bond,
    curr.instrument_currency as most_used_currency,

    round(
        mt.total_buys / nullif(mt.total_sells, 0),
        2
    ) as buy_sell_ratio

from months m

left join asset_ranking stock
    on stock.month_start = m.month_start
   and stock.asset_type = 'stock'
   and stock.rn = 1

left join asset_ranking bond
    on bond.month_start = m.month_start
   and bond.asset_type = 'bond'
   and bond.rn = 1

left join currency_ranking curr
    on curr.month_start = m.month_start
   and curr.rn = 1

left join monthly_turnover mt
    on mt.month_start = m.month_start

order by m.month_start;


--4. Вывести список всех пользователей, у которых открыт ИИС, 
--имеют договор на кредитную и дебетовую карту и при этом их дебетовая карта имеет тариф с платным ежегодным обслуживанием. 
--Отчет представить в виде: ФИО, ИНН пользователя, номер карты, дата последней транзакции с дебетовой карты на счет ИИС.

select
    u.full_name,
    u.inn,
    dc.card_number,
    max(bt.transaction_at) as last_transfer_at

from app_user u

join broker_contract bc
    on bc.user_id = u.user_id
   and bc.contract_type = 'iis'
   and bc.status = 'active'
   and bc.closing_date is null

join broker_wallet bw
    on bw.broker_contract_id = bc.contract_id

join bank_card dc
    on dc.user_id = u.user_id
   and dc.card_type = 'debit'

join card_service_contract dsc
    on dsc.card_id = dc.card_id
   and dsc.closing_date is null

join card_tariff dt
    on dt.tariff_id = dsc.tariff_id
   and dt.card_type = 'debit'
   and dt.annual_service_cost > 0

left join bank_transaction bt
    on bt.wallet_id = bw.wallet_id
   and bt.card_id = dc.card_id
   and bt.direction = 'card_to_wallet'
   and bt.status in ('success', 'completed')

where exists (
    select 1
    from bank_card cc
    join card_service_contract csc
        on csc.card_id = cc.card_id
    where cc.user_id = u.user_id
      and cc.card_type = 'credit'
      and csc.closing_date is null
)

group by
    u.user_id,
    dc.card_id

order by u.full_name, dc.card_number;


--5. Получить данные о неудачных сделках для каждой биржи, вывести кол-во таких сделок и название биржи.
--Для вывода в таком виде гуглить “sql crosstab”.

create extension if not exists tablefunc;

select
    e.exchange_name,
    ct.failed_count

from crosstab(
    $$
    with trade_events as (
        select
            a.exchange_id,
            case
                when bt.status in ('rejected', 'failed')
                    then 'rejected'
                when bt.status in ('success', 'executed')
                    then 'success'
            end as trade_status

        from broker_transaction bt

        join asset a
            on a.asset_id = bt.asset_id

        where bt.status in (
            'rejected', 'failed', 'success', 'executed'
        )
    )

    select
        e.exchange_id::text,
        st.status,
        count(te.exchange_id)::bigint

    from stock_exchange e

    cross join (
        values
            ('rejected'::text),
            ('success'::text)
    ) as st(status)

    left join trade_events te
        on te.exchange_id = e.exchange_id
       and te.trade_status = st.status

    group by e.exchange_id, st.status
    order by 1, 2
    $$,

    $$
    values
        ('rejected'::text),
        ('success'::text)
    $$

) as ct (
    exchange_id text,
    failed_count bigint,
    successful_count bigint
)

join stock_exchange e
    on e.exchange_id::text = ct.exchange_id

order by
    ct.failed_count desc,
    e.exchange_name;


--6. Для каждого договора вывести: сколько других договоров открылось в тот же месяц года, 
--сколько других договоров закрылось в тот же месяц года, 
--сколько других договоров по дате открытия/закрытия пересекается с датой открытия/закрытия договора


select
    bc.contract_number,

    (
        select count(*)
        from broker_contract other_bc
        where other_bc.contract_id <> bc.contract_id
          and date_trunc('month', other_bc.opening_date) =
              date_trunc('month', bc.opening_date)
    ) as opened_same_month,

    (
        select count(*)
        from broker_contract other_bc
        where other_bc.contract_id <> bc.contract_id
          and bc.closing_date is not null
          and date_trunc('month', other_bc.closing_date) =
              date_trunc('month', bc.closing_date)
    ) as closed_same_month,

    (
        select count(*)
        from broker_contract other_bc
        where other_bc.contract_id <> bc.contract_id
          and other_bc.opening_date <=
              coalesce(bc.closing_date, 'infinity'::date)
          and bc.opening_date <=
              coalesce(other_bc.closing_date, 'infinity'::date)
    ) as overlapping_contracts

from broker_contract bc

order by bc.contract_id;















