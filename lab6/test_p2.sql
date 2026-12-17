
begin;

create temporary table lab6_p2_expected (
    test_name text primary key,
    request_id bigint not null,
    expected_status text not null,
    expected_reason text,
    sort_order int not null
) on commit drop;

do $$
declare
    v_suffix text :=
        substr(md5(clock_timestamp()::text || random()::text), 1, 16);

    v_user_id bigint;
    v_exchange_id bigint;

    v_asset_rub bigint;
    v_asset_usd bigint;
    v_asset_no_rate bigint;
    v_asset_currency bigint;

    v_contract_active bigint;
    v_contract_blocked bigint;
    v_contract_inactive bigint;

    v_wallet_active bigint;
    v_wallet_blocked bigint;
    v_wallet_inactive bigint;

    v_request_id bigint;
    v_rub_buy_request bigint;
    v_usd_buy_request bigint;
    v_insufficient_rub_request bigint;
    v_insufficient_lots_request bigint;

    v_bad_count integer;

begin
    -- Создание пользователя.
    insert into app_user (
        bank_client_id, snils, inn,
        full_name, email, phone,
        password_hash, registration_date,
        passport_series, passport_number
    )
    values (
        'lab6_p2_' || v_suffix,
        'snils_p2_' || v_suffix,
        '000000000000',
        'ЛР6 Пользователь для торговых операций',
        'p2_' || v_suffix || '@example.test',
        '+79990000001',
        'test-only',
        current_date,
        'P2_' || v_suffix,
        '01'
    )
    returning user_id into v_user_id;

    -- Создание биржи.
    insert into stock_exchange (exchange_name)
    values ('ЛР6 Биржа для торгов ' || v_suffix)
    returning exchange_id into v_exchange_id;

    -- Рублёвая акция.
    -- Покупка: 50 RUB, продажа: 45 RUB.
    -- Размер лота: 2 акции.
    insert into asset (
        asset_code, exchange_id, asset_name,
        asset_type, currency,
        buy_price, sell_price, min_lot_size
    )
    values (
        'P2R_' || v_suffix,
        v_exchange_id,
        'Тестовая рублёвая акция',
        'stock',
        'RUB',
        50.00,
        45.00,
        2
    )
    returning asset_id into v_asset_rub;

    -- Долларовая акция.
    -- Покупка: 3 USD, продажа: 2.5 USD.
    -- Размер лота: 1 акция.
    insert into asset (
        asset_code, exchange_id, asset_name,
        asset_type, currency,
        buy_price, sell_price, min_lot_size
    )
    values (
        'P2U_' || v_suffix,
        v_exchange_id,
        'Тестовая долларовая акция',
        'stock',
        'USD',
        3.00,
        2.50,
        1
    )
    returning asset_id into v_asset_usd;

    -- Акция с валютой без доступного курса.
    insert into asset (
        asset_code, exchange_id, asset_name,
        asset_type, currency,
        buy_price, sell_price, min_lot_size
    )
    values (
        'P2N_' || v_suffix,
        v_exchange_id,
        'Акция без валютного курса',
        'stock',
        'ZZZ',
        5.00,
        4.00,
        1
    )
    returning asset_id into v_asset_no_rate;

    -- Валютный актив для отдельной проверки.
    insert into asset (
        asset_code, asset_name,
        asset_type, currency
    )
    values (
        'P2C_' || v_suffix,
        'Тестовый валютный актив',
        'currency',
        'RUB'
    )
    returning asset_id into v_asset_currency;

    -- Курс: 1 USD = 90 RUB.
    insert into exchange_rate (
        currency, valid_at, rate_to_rub
    )
    values (
        'USD', clock_timestamp(), 90.00000000
    );

    -- Создание договоров.
    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'P2_ACTIVE_' || v_suffix,
        v_user_id, current_date, 'regular', 'active'
    )
    returning contract_id into v_contract_active;

    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'P2_BLOCKED_' || v_suffix,
        v_user_id, current_date, 'regular', 'blocked'
    )
    returning contract_id into v_contract_blocked;

    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'P2_INACTIVE_' || v_suffix,
        v_user_id, current_date, 'regular', 'active'
    )
    returning contract_id into v_contract_inactive;

    -- Создание кошельков.
    insert into broker_wallet (
        broker_contract_id, balance,
        profit_loss, currency, status
    )
    values (
        v_contract_active, 1000.00, 0, 'RUB', 'active'
    )
    returning wallet_id into v_wallet_active;

    insert into broker_wallet (
        broker_contract_id, balance,
        profit_loss, currency, status
    )
    values (
        v_contract_blocked, 500.00, 0, 'RUB', 'active'
    )
    returning wallet_id into v_wallet_blocked;

    insert into broker_wallet (
        broker_contract_id, balance,
        profit_loss, currency, status
    )
    values (
        v_contract_inactive, 500.00, 0, 'RUB', 'inactive'
    )
    returning wallet_id into v_wallet_inactive;

    -- Тест 1. Успешная покупка 3 лотов RUB.
    -- 3 * 2 = 6 акций.
    -- Стоимость: 3 * 2 * 50 = 300 RUB.
    -- Баланс: 1000 -> 700.
    call proc_lab6_trade_security(
        v_contract_active, 'buy', v_asset_rub, 3
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    v_rub_buy_request := v_request_id;

    insert into lab6_p2_expected
    values (
        '01: покупка рублёвой акции',
        v_request_id, 'success', null, 1
    );

    -- Тест 2. Успешная покупка 2 лотов USD.
    -- 2 * 1 = 2 акции.
    -- Стоимость: 2 * 1 * 3 * 90 = 540 RUB.
    -- Баланс: 700 -> 160.
    call proc_lab6_trade_security(
        v_contract_active, 'buy', v_asset_usd, 2
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    v_usd_buy_request := v_request_id;

    insert into lab6_p2_expected
    values (
        '02: покупка долларовой акции',
        v_request_id, 'success', null, 2
    );

    -- Тест 3. Успешная продажа 1 лота RUB.
    -- Продаём 2 акции.
    -- Выручка: 1 * 2 * 45 = 90 RUB.
    -- Баланс: 160 -> 250.
    -- Рублёвых акций осталось 4.
    call proc_lab6_trade_security(
        v_contract_active, 'sell', v_asset_rub, 1
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    insert into lab6_p2_expected
    values (
        '03: продажа рублёвой акции',
        v_request_id, 'success', null, 3
    );

    -- Тест 4. Недостаточно рублей.
    -- Нужно 300 RUB, доступно 250.
    call proc_lab6_trade_security(
        v_contract_active, 'buy', v_asset_rub, 3
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    v_insufficient_rub_request := v_request_id;

    insert into lab6_p2_expected
    values (
        '04: недостаточно рублей',
        v_request_id, 'rejected', 'insufficient_rub', 4
    );

    -- Тест 5. Недостаточно акций для продажи.
    -- Есть 4 акции, пытаемся продать 5 лотов (10 акций).
    call proc_lab6_trade_security(
        v_contract_active, 'sell', v_asset_rub, 5
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    v_insufficient_lots_request := v_request_id;

    insert into lab6_p2_expected
    values (
        '05: недостаточно акций',
        v_request_id, 'rejected', 'insufficient_lots', 5
    );

    -- Тест 6. Заблокированный договор.
    call proc_lab6_trade_security(
        v_contract_blocked, 'buy', v_asset_rub, 1
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_blocked;

    insert into lab6_p2_expected
    values (
        '06: заблокированный договор',
        v_request_id, 'rejected', 'contract_blocked', 6
    );

    -- Тест 7. Неактивный кошелёк.
    call proc_lab6_trade_security(
        v_contract_inactive, 'buy', v_asset_rub, 1
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_inactive;

    insert into lab6_p2_expected
    values (
        '07: неактивный кошелёк',
        v_request_id, 'rejected', 'wallet_inactive', 7
    );

    -- Тест 8. Нулевое количество лотов.
    call proc_lab6_trade_security(
        v_contract_active, 'buy', v_asset_rub, 0
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    insert into lab6_p2_expected
    values (
        '08: нулевое количество лотов',
        v_request_id, 'rejected', 'invalid_lot_count', 8
    );

    -- Тест 9. Нет курса валюты ZZZ.
    call proc_lab6_trade_security(
        v_contract_active, 'buy', v_asset_no_rate, 1
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    insert into lab6_p2_expected
    values (
        '09: отсутствует курс',
        v_request_id, 'rejected', 'rate_not_found', 9
    );

    -- Проверка: отказы не изменили баланс и позиции.
    if (select balance
        from broker_wallet
        where wallet_id = v_wallet_active) <> 250.00
       or
       (select quantity
        from portfolio_position
        where broker_contract_id = v_contract_active
          and asset_id = v_asset_rub) <> 4.00000000
       or
       (select quantity
        from portfolio_position
        where broker_contract_id = v_contract_active
          and asset_id = v_asset_usd) <> 2.00000000
    then
        raise exception
            'Отклонённая операция изменила баланс или позиции';
    end if;

    -- Тест 10. Успешная продажа 1 лота USD.
    -- Продаём 1 акцию.
    -- Выручка: 1 * 1 * 2.5 * 90 = 225 RUB.
    -- Баланс: 250 -> 475.
    call proc_lab6_trade_security(
        v_contract_active, 'sell', v_asset_usd, 1
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    insert into lab6_p2_expected
    values (
        '10: продажа долларовой акции',
        v_request_id, 'success', null, 10
    );

    -- Тест 11. Несуществующий актив.
    call proc_lab6_trade_security(
        v_contract_active, 'buy', -1, 1
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    insert into lab6_p2_expected
    values (
        '11: актив не найден',
        v_request_id, 'rejected', 'asset_not_found', 11
    );

    -- Тест 12. Несуществующий договор.
    call proc_lab6_trade_security(
        -1, 'buy', v_asset_rub, 1
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = -1;

    insert into lab6_p2_expected
    values (
        '12: договор не найден',
        v_request_id, 'rejected', 'contract_not_found', 12
    );

    -- Тест 13. Попытка купить валютный актив
    -- через процедуру покупки ценных бумаг.
    call proc_lab6_trade_security(
        v_contract_active, 'buy', v_asset_currency, 1
    );

    select max(request_id) into v_request_id
    from broker_trade_request
    where contract_id_input = v_contract_active;

    insert into lab6_p2_expected
    values (
        '13: валютный актив',
        v_request_id, 'rejected',
        'currency_requires_conversion', 13
    );

    -- Проверка количества операций.
    select count(*) into v_bad_count
    from lab6_p2_expected;

    if v_bad_count <> 13 then
        raise exception
            'Ожидалось 13 операций, получено %', v_bad_count;
    end if;

    -- Проверка статусов и причин отказа
    -- в журнале и брокерских транзакциях.
    select count(*) into v_bad_count
    from lab6_p2_expected e
    left join broker_trade_request r
        on r.request_id = e.request_id
    left join broker_transaction bt
        on bt.broker_transaction_id = r.broker_transaction_id
    where r.request_id is null
       or r.status is distinct from e.expected_status
       or r.rejection_reason is distinct from e.expected_reason
       or (
           r.broker_transaction_id is not null
           and (
               bt.broker_transaction_id is null
               or bt.status is distinct from r.status
               or bt.rejection_reason
                  is distinct from r.rejection_reason
           )
       );

    if v_bad_count <> 0 then
        raise exception
            'Неверные статусы в % операциях', v_bad_count;
    end if;

    -- Четыре успешные операции должны создать
    -- исполненные брокерские транзакции.
    select count(*) into v_bad_count
    from broker_trade_request r
    join lab6_p2_expected e
        on e.request_id = r.request_id
    where r.status = 'success'
      and r.broker_transaction_id is not null;

    if v_bad_count <> 4 then
        raise exception
            'Ожидалось 4 исполненные брокерские сделки';
    end if;

    -- Отказы из-за денег и количества акций
    -- тоже должны сохраняться в broker_transaction.
    if not exists (
        select 1
        from broker_trade_request
        where request_id = v_insufficient_rub_request
          and broker_transaction_id is not null
    ) or not exists (
        select 1
        from broker_trade_request
        where request_id = v_insufficient_lots_request
          and broker_transaction_id is not null
    ) then
        raise exception
            'Не сохранены отклонённые брокерские транзакции';
    end if;

    -- Проверка расчёта рублёвой покупки.
    if not exists (
        select 1
        from broker_trade_request r
        join broker_transaction bt
            on bt.broker_transaction_id = r.broker_transaction_id
        where r.request_id = v_rub_buy_request
          and bt.asset_id = v_asset_rub
          and bt.execution_price = 50.00
          and bt.applied_rate_to_rub = 1.00000000
          and bt.calculated_value = 300.00
          and bt.position_id is not null
    ) then
        raise exception
            'Неправильно рассчитана рублёвая покупка';
    end if;

    -- Проверка расчёта долларовой покупки.
    if not exists (
        select 1
        from broker_trade_request r
        join broker_transaction bt
            on bt.broker_transaction_id = r.broker_transaction_id
        where r.request_id = v_usd_buy_request
          and bt.asset_id = v_asset_usd
          and bt.execution_price = 3.00
          and bt.applied_rate_to_rub = 90.00000000
          and bt.calculated_value = 540.00
          and bt.exchange_rate_id is not null
          and bt.position_id is not null
    ) then
        raise exception
            'Неправильно рассчитана долларовая покупка';
    end if;

    -- Проверка конечных балансов.
    if (select balance
        from broker_wallet
        where wallet_id = v_wallet_active) <> 475.00
       or
       (select balance
        from broker_wallet
        where wallet_id = v_wallet_blocked) <> 500.00
       or
       (select balance
        from broker_wallet
        where wallet_id = v_wallet_inactive) <> 500.00
    then
        raise exception 'Неверные конечные балансы';
    end if;

    -- Проверка количества единиц активов.
    if (select quantity
        from portfolio_position
        where broker_contract_id = v_contract_active
          and asset_id = v_asset_rub) <> 4.00000000
       or
       (select quantity
        from portfolio_position
        where broker_contract_id = v_contract_active
          and asset_id = v_asset_usd) <> 1.00000000
    then
        raise exception
            'Неверные итоговые позиции портфеля';
    end if;

    -- Отклонённые покупки не создают позиции.
    if exists (
        select 1
        from portfolio_position
        where broker_contract_id = v_contract_active
          and asset_id in (
              v_asset_no_rate,
              v_asset_currency
          )
    ) then
        raise exception
            'Отклонённая покупка создала позицию';
    end if;

    raise notice
        'Процедура №2: все 13 проверок успешно пройдены';
end;
$$;

-- Результаты для отчёта.
select
    e.test_name,
    r.request_id,
    r.broker_transaction_id,
    r.status as actual_status,
    r.rejection_reason as actual_reason,
    e.expected_status,
    e.expected_reason,
    case
        when r.status is not distinct from e.expected_status
         and r.rejection_reason is not distinct from e.expected_reason
        then 'PASS'
        else 'FAIL'
    end as test_result
from lab6_p2_expected e
join broker_trade_request r
    on r.request_id = e.request_id
order by e.sort_order;

rollback;





















