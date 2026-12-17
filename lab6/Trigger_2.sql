--Триггер 2 должен обеспечивать корректный контроль источника пополнения. При создании банковской транзакции 
--пополнения брокерского кошелька необходимо проверить тип карты-источника. Если карта кредитная, пополнение 
--запрещается: транзакция должна фиксироваться как «отклонена» с причиной «кредитная карта», а остатки карты и 
--кошелька не изменяются. Если карта дебетовая, то операция допускается, но при недостатке средств транзакция также 
--должна переходить в «отклонена» с соответствующей причиной.


-- Остатки банковских счетов
create table if not exists bank_account_balance (
    bank_account_number text primary key,
    balance numeric(18,2) not null
        check (balance >= 0)
);

-- Причина отклонения операции
alter table bank_transaction
    add column if not exists rejection_reason text;


create or replace function fn_lab6_guard_bank_transaction()
returns trigger
language plpgsql
as $$
declare
    v_contract_status text;
    v_wallet_status text;
    v_wallet_balance numeric(18,2);
    v_user_id bigint;

    v_card_type text;
    v_card_user_id bigint;
    v_account_number text;
    v_account_balance numeric(18,2);
begin
    -- Проверка допустимых значений операции
    if new.amount <= 0 then
        raise exception 'Сумма операции должна быть положительной'
            using errcode = '23514';
    end if;

    if new.direction not in ('card_to_wallet', 'wallet_to_card') then
        raise exception 'Некорректное направление операции'
            using errcode = '23514';
    end if;

    -- 1. Находим кошелёк и связанный договор
    -- Блокируем строки для защиты от параллельных изменений
    select bc.status, bw.status, bw.balance, bc.user_id
      into v_contract_status, v_wallet_status,
           v_wallet_balance, v_user_id
      from broker_wallet bw
      join broker_contract bc
        on bc.contract_id = bw.broker_contract_id
     where bw.wallet_id = new.wallet_id
     for update of bw, bc;

    if not found then
        raise exception 'Кошелёк % не найден', new.wallet_id
            using errcode = '23503';
    end if;

    -- 2. Проверяем договор
    if v_contract_status = 'blocked' then
        new.status := 'rejected';
        new.rejection_reason := 'contract_blocked';
        return new;
    end if;

    if v_contract_status = 'closed' then
        new.status := 'rejected';
        new.rejection_reason := 'contract_closed';
        return new;
    end if;

    -- 3. Проверяем кошелёк
    if v_wallet_status <> 'active' then
        new.status := 'rejected';
        new.rejection_reason := 'wallet_inactive';
        return new;
    end if;

    -- 4. Получаем карту, которой проводится операция
    select c.card_type, c.user_id, c.bank_account_number
      into v_card_type, v_card_user_id, v_account_number
      from bank_card c
     where c.card_id = new.card_id
     for share;

    if not found then
        raise exception 'Карта % не найдена', new.card_id
            using errcode = '23503';
    end if;

    -- Карта должна принадлежать владельцу договора
    if v_card_user_id <> v_user_id then
        new.status := 'rejected';
        new.rejection_reason := 'card_owner_mismatch';
        return new;
    end if;

    -- 5. Пополнение с кредитной карты запрещено
    if new.direction = 'card_to_wallet'
       and v_card_type = 'credit' then

        new.status := 'rejected';
        new.rejection_reason := 'credit_card';
        return new;
    end if;

    -- 6. Получаем баланс банковского счёта
    select balance
      into v_account_balance
      from bank_account_balance
     where bank_account_number = v_account_number
     for update;

    if not found then
        new.status := 'rejected';
        new.rejection_reason := 'bank_account_not_found';
        return new;
    end if;

    -- 7. Пополнение кошелька
    if new.direction = 'card_to_wallet' then

        if v_account_balance < new.amount then
            new.status := 'rejected';
            new.rejection_reason := 'insufficient_card_funds';
            return new;
        end if;

        -- Списываем деньги с банковского счёта
        update bank_account_balance
           set balance = balance - new.amount
         where bank_account_number = v_account_number;

        -- Зачисляем деньги на брокерский кошелёк
        update broker_wallet
           set balance = balance + new.amount
         where wallet_id = new.wallet_id;

    -- 8. Вывод денег с брокерского кошелька
    elsif new.direction = 'wallet_to_card' then

        if v_wallet_balance < new.amount then
            new.status := 'rejected';
            new.rejection_reason := 'insufficient_wallet_funds';
            return new;
        end if;

        -- Списываем деньги с кошелька
        update broker_wallet
           set balance = balance - new.amount
         where wallet_id = new.wallet_id;

        -- Зачисляем деньги на банковский счёт
        update bank_account_balance
           set balance = balance + new.amount
         where bank_account_number = v_account_number;

    end if;

    -- 9. Успешная операция
    new.status := 'success';
    new.rejection_reason := null;

    return new;
end;
$$;


-- Удаляем предыдущую версию триггера, если она есть
drop trigger if exists trg_lab6_guard_bank_transaction
    on bank_transaction;

-- Создаём триггер
create trigger trg_lab6_guard_bank_transaction
    before insert on bank_transaction
    for each row
    execute function fn_lab6_guard_bank_transaction();















