begin;

select lab8_test.withdraw_naive(1, 800);




commit;



begin;


select lab8_test.withdraw_locked(1, 800);


commit;



begin;

select lab8_test.withdraw_atomic(1, 800);

commit;


--deadlock
begin;

select lab8_test.withdraw_locked(1, 100);

select lab8_test.withdraw_locked(2, 100);

commit;


-- Устранение deadlock:
-- блокировка кошельков в одинаковом порядке

begin;

select lab8_test.withdraw_locked(1, 100);

select lab8_test.withdraw_locked(2, 100);

commit;


