-- Триггер 1 должен обеспечивать запрет торговых операций и денежных движений по неактивным договорам.
-- При попытке создать банковскую транзакцию пополнения/вывода или брокерскую транзакцию покупки/продажи 
-- система обязана проверить статус брокерского договора и связанного кошелька. 
-- Если договор или кошелек находятся в статусе «заблокирован» или «закрыт», операция отменяется, статус устанавливается «отклонена», 
-- а в записи фиксируется причина отказа. 
-- Для корректной работы аудита отказ должен сохраняться как факт, а не просто «не вставляться строка».



alter table broker_transaction
    add column if not exists rejection_reason text;

create or replace function fn_lab6_guard_broker_transaction()
returns trigger
language plpgsql
as $$
declare
    v_contract_status text;
    v_wallet_status   text;
begin
    -- Блокируем читаемые строки от конкурентного изменения статуса
    -- до завершения текущей транзакции
    select bc.status, bw.status
      into v_contract_status, v_wallet_status
      from broker_wallet bw
      join broker_contract bc on bc.contract_id = bw.broker_contract_id
     where bw.wallet_id = new.wallet_id
     for share of bw, bc;

    if not found then
        -- Отсутствующий wallet_id нарушает FK, это ошибка целостности,
        -- а не бизнес-отказ, который можно сохранить как транзакцию
        raise exception 'Брокерский кошелёк с wallet_id=% не найден', new.wallet_id
            using errcode = '23503';
    end if;

    if v_contract_status = 'blocked' then
        new.status := 'rejected';
        new.rejection_reason := 'contract_blocked';

    elsif v_contract_status = 'closed' then
        new.status := 'rejected';
        new.rejection_reason := 'contract_closed';

    elsif v_wallet_status <> 'active' then
        -- В исходной схеме статусы кошелька: active / inactive
        new.status := 'rejected';
        new.rejection_reason := 'wallet_inactive';

    else
        -- Триггер только разрешает дальнейшее проведение операции
        -- Само списание денег и активов выполнит процедура №2
        new.status := 'pending';
        new.rejection_reason := null;
    end if;

    -- Даже отклонённую запись сохраняем для аудита
    -- При отказе деньги и активы здесь НЕ меняются
    return new;
end;
$$;

drop trigger if exists trg_lab6_guard_broker_transaction
    on broker_transaction;

create trigger trg_lab6_guard_broker_transaction
    before insert on broker_transaction
    for each row
    execute function fn_lab6_guard_broker_transaction();











