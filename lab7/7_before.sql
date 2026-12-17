-- 1. Пользователи, которые пополняли брокерский
-- счёт с дебетовой карты за последний месяц,
-- но не совершали сделок за это время.



begin;

drop index lab7_bench.idx_lab7_broker_wallet_time;
drop index if exists lab7_bench.idx_lab7_broker_transaction_date;

explain (analyze, buffers)

select
    u.full_name,
    bc.contract_number,
    bw.balance,
    bw.profit_loss,
    max(bt.transaction_at) as last_deposit_at,

    (
        select max(t.transaction_at)
        from lab7_bench.broker_transaction t
        where t.wallet_id = bw.wallet_id
          and t.status in ('success', 'executed')
    ) as last_trade_at

from lab7_bench.app_user u

join lab7_bench.broker_contract bc
    on bc.user_id = u.user_id

join lab7_bench.broker_wallet bw
    on bw.broker_contract_id = bc.contract_id

join lab7_bench.bank_transaction bt
    on bt.wallet_id = bw.wallet_id

join lab7_bench.bank_card card
    on card.card_id = bt.card_id

where card.user_id = u.user_id
  and card.card_type = 'debit'
  and bt.direction = 'card_to_wallet'
  and bt.status in ('success', 'completed')
  and bt.transaction_at >= now() - interval '1 month'
  and bt.transaction_at <= now()

  and not exists (
      select 1
      from lab7_bench.broker_transaction t

      join lab7_bench.broker_wallet bw2
          on bw2.wallet_id = t.wallet_id

      join lab7_bench.broker_contract bc2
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



rollback;



--subplan Seq Scan

