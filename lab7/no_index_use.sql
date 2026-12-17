create index if not exists idx_lab7_broker_transaction_date
on lab7_bench.broker_transaction (transaction_at);


analyze lab7_bench.bank_transaction;

--1
explain (analyze, buffers)
select *
from lab7_bench.broker_transaction
where extract(month from transaction_at) = 6;



--2
explain (analyze, buffers)
select *
from lab7_bench.broker_transaction 
where transaction_at >= date '2024-01-01'
and transaction_at < date '2025-01-01'




--3
explain (analyze, buffers)
select *
from lab7_bench.broker_transaction
where transaction_at >= date '2024-12-01'
   or operation_type = 'buy';


drop index if exists lab7_bench.idx_lab7_broker_transaction_date;


