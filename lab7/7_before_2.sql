-- 3. Статистика операций с активами
-- по каждому месяцу 2024 года.

explain (analyze, buffers)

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

    from lab7_bench.broker_transaction bt
	
    join lab7_bench.asset a on a.asset_id = bt.asset_id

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


