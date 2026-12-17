begin;

-- Временная таблица ожидаемых результатов
create temporary table lab6_t1_expected (
    test_name text primary key,
    broker_transaction_id bigint not null,
    expected_status text not null,
    expected_reason text,
    sort_order int not null
) on commit drop;

do $$
declare
    v_suffix text := substr(md5(clock_timestamp()::text || random()::text), 1, 16);

    v_user_id bigint;
    v_exchange_id bigint;
    v_asset_id bigint;

    v_contract_active bigint;
    v_contract_blocked bigint;
    v_contract_closed bigint;
    v_contract_inactive_wallet bigint;

    v_wallet_active bigint;
    v_wallet_blocked bigint;
    v_wallet_closed bigint;
    v_wallet_inactive bigint;

    v_tx_id bigint;
    v_bad_count integer;

begin
    -- Создание пользователя
    insert into app_user (
        bank_client_id, snils, inn, full_name, email, phone,
        password_hash, registration_date, passport_series, passport_number
    )
    values (
        'lab6_t1_' || v_suffix,
        'snils_lab6_' || v_suffix,
        '000000000000',
        'ЛР6 Тестовый пользователь',
        'lab6_' || v_suffix || '@example.test',
        '+70000000000',
        'test-only',
        current_date,
        'LAB6_' || v_suffix,
        '01'
    )
    returning user_id into v_user_id;

    -- Создание биржи
    insert into stock_exchange (exchange_name)
    values ('ЛР6 тестовая биржа ' || v_suffix)
    returning exchange_id into v_exchange_id;

    -- Создание финансового актива
    insert into asset (
        asset_code, exchange_id, asset_name, asset_type,
        currency, buy_price, sell_price, min_lot_size
    )
    values (
        'L6_' || v_suffix,
        v_exchange_id,
        'Тестовая акция ЛР6',
        'stock',
        'RUB',
        100.00,
        98.00,
        1
    )
    returning asset_id into v_asset_id;

    -- Активный договор
    insert into broker_contract (
        contract_number, user_id, opening_date, contract_type, status
    )
    values (
        'T1_ACTIVE_' || v_suffix,
        v_user_id, current_date, 'regular', 'active'
    )
    returning contract_id into v_contract_active;

    -- Заблокированный договор
    insert into broker_contract (
        contract_number, user_id, opening_date, contract_type, status
    )
    values (
        'T1_BLOCKED_' || v_suffix,
        v_user_id, current_date, 'regular', 'blocked'
    )
    returning contract_id into v_contract_blocked;

    -- Закрытый договор
    insert into broker_contract (
        contract_number, user_id, opening_date, contract_type, status
    )
    values (
        'T1_CLOSED_' || v_suffix,
        v_user_id, current_date, 'regular', 'closed'
    )
    returning contract_id into v_contract_closed;

    -- Активный договор для проверки неактивного кошелька
    insert into broker_contract (
        contract_number, user_id, opening_date, contract_type, status
    )
    values (
        'T1_WALLET_' || v_suffix,
        v_user_id, current_date, 'regular', 'active'
    )
    returning contract_id into v_contract_inactive_wallet;

    -- Создание четырёх кошельков
    insert into broker_wallet (
        broker_contract_id, balance, profit_loss, currency, status
    )
    values (
        v_contract_active, 1000.00, 0.00, 'RUB', 'active'
    )
    returning wallet_id into v_wallet_active;

    insert into broker_wallet (
        broker_contract_id, balance, profit_loss, currency, status
    )
    values (
        v_contract_blocked, 1000.00, 0.00, 'RUB', 'active'
    )
    returning wallet_id into v_wallet_blocked;

    insert into broker_wallet (
        broker_contract_id, balance, profit_loss, currency, status
    )
    values (
        v_contract_closed, 1000.00, 0.00, 'RUB', 'active'
    )
    returning wallet_id into v_wallet_closed;

    insert into broker_wallet (
        broker_contract_id, balance, profit_loss, currency, status
    )
    values (
        v_contract_inactive_wallet, 1000.00, 0.00, 'RUB', 'inactive'
    )
    returning wallet_id into v_wallet_inactive;

    -- Тест 1. Активный договор и активный кошелёк
    -- Ожидается pending
    insert into broker_transaction (
        wallet_id, asset_id, operation_type, lot_count,
        calculated_value, instrument_currency, status, transaction_at
    )
    values (
        v_wallet_active, v_asset_id, 'buy', 1,
        100.00, 'RUB', 'pending', clock_timestamp()
    )
    returning broker_transaction_id into v_tx_id;

    insert into lab6_t1_expected
    values (
        '01: активный договор',
        v_tx_id, 'pending', null, 1
    );

    -- Тест 2. Заблокированный договор
    -- Ожидается rejected
    insert into broker_transaction (
        wallet_id, asset_id, operation_type, lot_count,
        calculated_value, instrument_currency, status, transaction_at
    )
    values (
        v_wallet_blocked, v_asset_id, 'buy', 1,
        100.00, 'RUB', 'pending', clock_timestamp()
    )
    returning broker_transaction_id into v_tx_id;

    insert into lab6_t1_expected
    values (
        '02: заблокированный договор',
        v_tx_id, 'rejected', 'contract_blocked', 2
    );

    -- Тест 3. Закрытый договор
    -- Ожидается rejected
    insert into broker_transaction (
        wallet_id, asset_id, operation_type, lot_count,
        calculated_value, instrument_currency, status, transaction_at
    )
    values (
        v_wallet_closed, v_asset_id, 'buy', 1,
        100.00, 'RUB', 'pending', clock_timestamp()
    )
    returning broker_transaction_id into v_tx_id;

    insert into lab6_t1_expected
    values (
        '03: закрытый договор',
        v_tx_id, 'rejected', 'contract_closed', 3
    );

    -- Тест 4. Неактивный кошелёк
    -- Ожидается rejected
    insert into broker_transaction (
        wallet_id, asset_id, operation_type, lot_count,
        calculated_value, instrument_currency, status, transaction_at
    )
    values (
        v_wallet_inactive, v_asset_id, 'buy', 1,
        100.00, 'RUB', 'pending', clock_timestamp()
    )
    returning broker_transaction_id into v_tx_id;

    insert into lab6_t1_expected
    values (
        '04: неактивный кошелёк',
        v_tx_id, 'rejected', 'wallet_inactive', 4
    );

    -- Тест 5. Массовая вставка четырёх операций
    with inserted as (
        insert into broker_transaction (
            wallet_id, asset_id, operation_type, lot_count,
            calculated_value, instrument_currency, status, transaction_at
        )
        values
            (v_wallet_active, v_asset_id, 'buy', 7, 700.00, 'RUB', 'pending', clock_timestamp()),
            (v_wallet_blocked, v_asset_id, 'buy', 7, 700.00, 'RUB', 'pending', clock_timestamp()),
            (v_wallet_closed, v_asset_id, 'buy', 7, 700.00, 'RUB', 'pending', clock_timestamp()),
            (v_wallet_inactive, v_asset_id, 'buy', 7, 700.00, 'RUB', 'pending', clock_timestamp())
        returning broker_transaction_id, wallet_id
    )
    insert into lab6_t1_expected (
        test_name, broker_transaction_id, expected_status,
        expected_reason, sort_order
    )
    select
        v.test_name,
        i.broker_transaction_id,
        v.expected_status,
        v.expected_reason,
        v.sort_order
    from inserted i
    join (
        values
            (v_wallet_active, '05: mass / активный', 'pending', null::text, 5),
            (v_wallet_blocked, '06: mass / заблокирован', 'rejected', 'contract_blocked', 6),
            (v_wallet_closed, '07: mass / закрыт', 'rejected', 'contract_closed', 7),
            (v_wallet_inactive, '08: mass / неактивный', 'rejected', 'wallet_inactive', 8)
    ) as v (
        wallet_id, test_name, expected_status, expected_reason, sort_order
    )
        on i.wallet_id = v.wallet_id;

    -- Проверка количества созданных транзакций
    select count(*) into v_bad_count
    from lab6_t1_expected;

    if v_bad_count <> 8 then
        raise exception 'Ожидалось 8 записей, получено %', v_bad_count;
    end if;

    -- Проверка статусов и причин отказа
    select count(*) into v_bad_count
    from lab6_t1_expected e
    left join broker_transaction bt
        on bt.broker_transaction_id = e.broker_transaction_id
    where bt.broker_transaction_id is null
       or bt.status is distinct from e.expected_status
       or bt.rejection_reason is distinct from e.expected_reason;

    if v_bad_count <> 0 then
        raise exception 'Не прошли проверки статусов: %', v_bad_count;
    end if;

    -- Проверка неизменности балансов
    select count(*) into v_bad_count
    from broker_wallet
    where wallet_id in (
        v_wallet_active,
        v_wallet_blocked,
        v_wallet_closed,
        v_wallet_inactive
    )
    and (
        balance <> 1000.00
        or profit_loss <> 0.00
    );

    if v_bad_count <> 0 then
        raise exception 'Триггер изменил балансы кошельков';
    end if;

    -- Проверка отсутствия новых позиций
    if exists (
        select 1
        from portfolio_position
        where broker_contract_id in (
            v_contract_active,
            v_contract_blocked,
            v_contract_closed,
            v_contract_inactive_wallet
        )
    ) then
        raise exception 'Триггер создал позиции портфеля';
    end if;

    raise notice 'Триггер №1: все 8 проверок успешно пройдены';
end;
$$;

-- Вывод результатов для отчёта
select
    e.test_name,
    bt.broker_transaction_id,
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
from lab6_t1_expected e
join broker_transaction bt
    on bt.broker_transaction_id = e.broker_transaction_id
order by e.sort_order;

-- Откат тестовых изменений
rollback;

















