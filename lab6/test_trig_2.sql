begin;

create temporary table lab6_t2_expected (
    test_name text primary key,
    bank_transaction_id bigint not null,
    expected_status text not null,
    expected_reason text,
    sort_order int not null
) on commit drop;


do $$
declare
    v_suffix text :=
        substr(md5(clock_timestamp()::text || random()::text), 1, 16);

    v_user_id bigint;

    v_contract_active bigint;
    v_contract_blocked bigint;
    v_contract_inactive bigint;

    v_wallet_active bigint;
    v_wallet_blocked bigint;
    v_wallet_inactive bigint;

    v_card_debit bigint;
    v_card_credit bigint;

    v_account_debit text;
    v_account_credit text;

    v_tx_id bigint;
    v_bad_count int;

begin


    insert into app_user (
        bank_client_id, snils, inn, full_name, email, phone,
        password_hash, registration_date,
        passport_series, passport_number
    )
    values (
        'lab6_t2_' || v_suffix,
        'snils_t2_' || v_suffix,
        '000000000000',
        'ЛР6 Тестовый пользователь 2',
        'lab6_t2_' || v_suffix || '@example.test',
        '+70000000000',
        'test-only',
        current_date,
        'L6B_' || v_suffix,
        '01'
    )
    returning user_id into v_user_id;


    -- Три брокерских договора.

    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'T2_ACTIVE_' || v_suffix,
        v_user_id, current_date, 'regular', 'active'
    )
    returning contract_id into v_contract_active;

    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'T2_BLOCKED_' || v_suffix,
        v_user_id, current_date, 'regular', 'blocked'
    )
    returning contract_id into v_contract_blocked;

    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'T2_INACTIVE_' || v_suffix,
        v_user_id, current_date, 'regular', 'active'
    )
    returning contract_id into v_contract_inactive;


    -- Три кошелька.

    insert into broker_wallet (
        broker_contract_id, balance,
        profit_loss, currency, status
    )
    values (v_contract_active, 500.00, 0, 'RUB', 'active')
    returning wallet_id into v_wallet_active;

    insert into broker_wallet (
        broker_contract_id, balance,
        profit_loss, currency, status
    )
    values (v_contract_blocked, 300.00, 0, 'RUB', 'active')
    returning wallet_id into v_wallet_blocked;

    insert into broker_wallet (
        broker_contract_id, balance,
        profit_loss, currency, status
    )
    values (v_contract_inactive, 300.00, 0, 'RUB', 'inactive')
    returning wallet_id into v_wallet_inactive;


    -- Два банковских счёта.

    v_account_debit := 'LAB6_DEBIT_' || v_suffix;
    v_account_credit := 'LAB6_CREDIT_' || v_suffix;

    insert into bank_account_balance (
        bank_account_number, balance
    )
    values
        (v_account_debit, 1000.00),
        (v_account_credit, 1000.00);


    -- Дебетовая карта.

    insert into bank_card (
        card_number, user_id, bank_account_number,
        card_type, cvv
    )
    values (
        'D' || substr(v_suffix, 1, 11),
        v_user_id,
        v_account_debit,
        'debit',
        '123'
    )
    returning card_id into v_card_debit;


    -- Кредитная карта.

    insert into bank_card (
        card_number, user_id, bank_account_number,
        card_type, cvv
    )
    values (
        'C' || substr(v_suffix, 1, 11),
        v_user_id,
        v_account_credit,
        'credit',
        '123'
    )
    returning card_id into v_card_credit;


    -- ТЕСТ 1: УСПЕШНОЕ ПОПОЛНЕНИЕ
    -- Ожидается success

    insert into bank_transaction (
        wallet_id, card_id, direction, amount,
        transaction_at, status
    )
    values (
        v_wallet_active, v_card_debit,
        'card_to_wallet', 200.00,
        clock_timestamp(), 'pending'
    )
    returning bank_transaction_id into v_tx_id;

    insert into lab6_t2_expected
    values (
        '01: пополнение дебетовой картой',
        v_tx_id, 'success', null, 1
    );

    -- Проверяем реальное движение денег.
    if (select balance from broker_wallet
        where wallet_id = v_wallet_active) <> 700.00
       or
       (select balance from bank_account_balance
        where bank_account_number = v_account_debit) <> 800.00
    then
        raise exception 'Тест 1: неверные балансы после пополнения';
    end if;


    -- ТЕСТ 2: ПОПОЛНЕНИЕ КРЕДИТНОЙ КАРТОЙ
    -- Ожидается rejected / credit_card

    insert into bank_transaction (
        wallet_id, card_id, direction, amount,
        transaction_at, status
    )
    values (
        v_wallet_active, v_card_credit,
        'card_to_wallet', 100.00,
        clock_timestamp(), 'pending'
    )
    returning bank_transaction_id into v_tx_id;

    insert into lab6_t2_expected
    values (
        '02: кредитная карта',
        v_tx_id, 'rejected', 'credit_card', 2
    );


    -- ТЕСТ 3: НЕДОСТАТОЧНО ДЕНЕГ НА КАРТЕ
    -- Ожидается rejected

    insert into bank_transaction (
        wallet_id, card_id, direction, amount,
        transaction_at, status
    )
    values (
        v_wallet_active, v_card_debit,
        'card_to_wallet', 900.00,
        clock_timestamp(), 'pending'
    )
    returning bank_transaction_id into v_tx_id;

    insert into lab6_t2_expected
    values (
        '03: недостаточно средств на карте',
        v_tx_id, 'rejected', 'insufficient_card_funds', 3
    );

    -- Отказы не должны изменять балансы.
    if (select balance from broker_wallet
        where wallet_id = v_wallet_active) <> 700.00
       or
       (select balance from bank_account_balance
        where bank_account_number = v_account_debit) <> 800.00
       or
       (select balance from bank_account_balance
        where bank_account_number = v_account_credit) <> 1000.00
    then
        raise exception 'Тесты 2-3: отказ изменил баланс';
    end if;


    -- ТЕСТ 4: УСПЕШНЫЙ ВЫВОД ДЕНЕГ
    -- Ожидается success

    insert into bank_transaction (
        wallet_id, card_id, direction, amount,
        transaction_at, status
    )
    values (
        v_wallet_active, v_card_debit,
        'wallet_to_card', 250.00,
        clock_timestamp(), 'pending'
    )
    returning bank_transaction_id into v_tx_id;

    insert into lab6_t2_expected
    values (
        '04: успешный вывод',
        v_tx_id, 'success', null, 4
    );

    if (select balance from broker_wallet
        where wallet_id = v_wallet_active) <> 450.00
       or
       (select balance from bank_account_balance
        where bank_account_number = v_account_debit) <> 1050.00
    then
        raise exception 'Тест 4: неверные балансы после вывода';
    end if;


    -- ТЕСТ 5: НЕДОСТАТОЧНО ДЕНЕГ НА КОШЕЛЬКЕ
    -- Ожидается rejected

    insert into bank_transaction (
        wallet_id, card_id, direction, amount,
        transaction_at, status
    )
    values (
        v_wallet_active, v_card_debit,
        'wallet_to_card', 999.00,
        clock_timestamp(), 'pending'
    )
    returning bank_transaction_id into v_tx_id;

    insert into lab6_t2_expected
    values (
        '05: недостаточно средств на кошельке',
        v_tx_id, 'rejected', 'insufficient_wallet_funds', 5
    );


    -- ТЕСТ 6: ЗАБЛОКИРОВАННЫЙ ДОГОВОР
    -- Ожидается rejected

    insert into bank_transaction (
        wallet_id, card_id, direction, amount,
        transaction_at, status
    )
    values (
        v_wallet_blocked, v_card_debit,
        'card_to_wallet', 10.00,
        clock_timestamp(), 'pending'
    )
    returning bank_transaction_id into v_tx_id;

    insert into lab6_t2_expected
    values (
        '06: заблокированный договор',
        v_tx_id, 'rejected', 'contract_blocked', 6
    );



    -- ТЕСТ 7: МАССОВАЯ ВСТАВКА (4 СТРОКИ)

    with inserted as (
        insert into bank_transaction (
            wallet_id, card_id, direction, amount,
            transaction_at, status
        )
        values
            (v_wallet_active, v_card_debit,
             'card_to_wallet', 50.00,
             clock_timestamp(), 'pending'),

            (v_wallet_inactive, v_card_debit,
             'card_to_wallet', 10.00,
             clock_timestamp(), 'pending'),

            (v_wallet_blocked, v_card_debit,
             'card_to_wallet', 10.00,
             clock_timestamp(), 'pending'),

            (v_wallet_active, v_card_credit,
             'card_to_wallet', 20.00,
             clock_timestamp(), 'pending')

        returning bank_transaction_id, wallet_id, card_id
    )
    insert into lab6_t2_expected (
        test_name, bank_transaction_id,
        expected_status, expected_reason, sort_order
    )
    select
        v.test_name,
        i.bank_transaction_id,
        v.expected_status,
        v.expected_reason,
        v.sort_order
    from inserted i
    join (
        values
            (v_wallet_active, v_card_debit,
             '07: mass / успешное пополнение',
             'success', null::text, 7),

            (v_wallet_inactive, v_card_debit,
             '08: mass / неактивный кошелёк',
             'rejected', 'wallet_inactive', 8),

            (v_wallet_blocked, v_card_debit,
             '09: mass / заблокированный договор',
             'rejected', 'contract_blocked', 9),

            (v_wallet_active, v_card_credit,
             '10: mass / кредитная карта',
             'rejected', 'credit_card', 10)

    ) as v(
        wallet_id, card_id, test_name,
        expected_status, expected_reason, sort_order
    )
        on i.wallet_id = v.wallet_id
       and i.card_id = v.card_id;



    -- АВТОМАТИЧЕСКАЯ ПРОВЕРКА РЕЗУЛЬТАТОВ

    -- Должны появиться 10 тестовых операций.
    select count(*) into v_bad_count
    from lab6_t2_expected;

    if v_bad_count <> 10 then
        raise exception
            'Ожидалось 10 операций, получено %', v_bad_count;
    end if;

    -- Сравниваем статусы и причины отказов.
    select count(*) into v_bad_count
    from lab6_t2_expected e
    left join bank_transaction bt
      on bt.bank_transaction_id = e.bank_transaction_id
    where bt.bank_transaction_id is null
       or bt.status is distinct from e.expected_status
       or bt.rejection_reason is distinct from e.expected_reason;

    if v_bad_count <> 0 then
        raise exception
            'Не совпали статусы или причины в % операциях',
            v_bad_count;
    end if;

    -- Проверяем конечные балансы.
    if (select balance from broker_wallet
        where wallet_id = v_wallet_active) <> 500.00
       or
       (select balance from broker_wallet
        where wallet_id = v_wallet_blocked) <> 300.00
       or
       (select balance from broker_wallet
        where wallet_id = v_wallet_inactive) <> 300.00
       or
       (select balance from bank_account_balance
        where bank_account_number = v_account_debit) <> 1000.00
       or
       (select balance from bank_account_balance
        where bank_account_number = v_account_credit) <> 1000.00
    then
        raise exception 'Триггер №2: неверные итоговые балансы';
    end if;

    raise notice
        'Триггер №2: все 10 проверок успешно пройдены';

end;
$$;


-- Результаты для отчёта.
select
    e.test_name,
    bt.bank_transaction_id,
    bt.status as actual_status,
    bt.rejection_reason as actual_reason,
    e.expected_status,
    e.expected_reason,
    case
        when bt.status is not distinct from e.expected_status
         and bt.rejection_reason is not distinct from e.expected_reason
        then 'PASS'
        else 'FAIL'
    end as test_result
from lab6_t2_expected e
join bank_transaction bt
    on bt.bank_transaction_id = e.bank_transaction_id
order by e.sort_order;


-- Удаляем тестовые изменения.
rollback;















