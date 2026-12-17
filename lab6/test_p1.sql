begin;

create temporary table lab6_p1_expected (
    test_name text primary key,
    conversion_id bigint not null,
    expected_status text not null,
    expected_reason text,
    sort_order int not null
) on commit drop;

do $$
declare
    v_suffix text :=
        substr(md5(clock_timestamp()::text || random()::text), 1, 16);

    v_phone_active text;
    v_phone_blocked text;
    v_phone_inactive text;
    v_phone_unknown text;

    v_user_active bigint;
    v_user_blocked bigint;
    v_user_inactive bigint;

    v_contract_active bigint;
    v_contract_blocked bigint;
    v_contract_inactive bigint;

    v_wallet_active bigint;
    v_wallet_blocked bigint;
    v_wallet_inactive bigint;

    v_asset_usd bigint;
    v_asset_eur bigint;

    v_conversion_id bigint;
    v_success_usd_1 bigint;
    v_success_usd_2 bigint;
    v_success_eur bigint;
    v_bad_count integer;

begin
    -- Проверяем наличие валютных активов.
    select asset_id into v_asset_usd
    from asset
    where asset_code = 'USDRUB'
      and asset_type = 'currency'
      and currency = 'RUB';

    select asset_id into v_asset_eur
    from asset
    where asset_code = 'EURRUB'
      and asset_type = 'currency'
      and currency = 'RUB';

    if v_asset_usd is null or v_asset_eur is null then
        raise exception 'В базе отсутствует актив USDRUB или EURRUB';
    end if;

    -- Создаём тестовые номера телефонов.
    v_phone_active :=
        '+7' || substr(
            translate(md5('a' || v_suffix), 'abcdef', '123456'),
            1, 10
        );

    v_phone_blocked :=
        '+7' || substr(
            translate(md5('b' || v_suffix), 'abcdef', '123456'),
            1, 10
        );

    v_phone_inactive :=
        '+7' || substr(
            translate(md5('c' || v_suffix), 'abcdef', '123456'),
            1, 10
        );

    v_phone_unknown :=
        '+7' || substr(
            translate(md5('d' || v_suffix), 'abcdef', '123456'),
            1, 10
        );

    -- Создаём трёх пользователей.
    insert into app_user (
        bank_client_id, snils, inn, full_name,
        email, phone, password_hash,
        registration_date, passport_series, passport_number
    )
    values (
        'p1_active_' || v_suffix,
        'snils_p1a_' || v_suffix,
        '000000000000',
        'ЛР6 Активный пользователь',
        'p1a_' || v_suffix || '@example.test',
        v_phone_active, 'test-only',
        current_date, 'P1A_' || v_suffix, '01'
    )
    returning user_id into v_user_active;

    insert into app_user (
        bank_client_id, snils, inn, full_name,
        email, phone, password_hash,
        registration_date, passport_series, passport_number
    )
    values (
        'p1_blocked_' || v_suffix,
        'snils_p1b_' || v_suffix,
        '000000000000',
        'ЛР6 Заблокированный пользователь',
        'p1b_' || v_suffix || '@example.test',
        v_phone_blocked, 'test-only',
        current_date, 'P1B_' || v_suffix, '01'
    )
    returning user_id into v_user_blocked;

    insert into app_user (
        bank_client_id, snils, inn, full_name,
        email, phone, password_hash,
        registration_date, passport_series, passport_number
    )
    values (
        'p1_inactive_' || v_suffix,
        'snils_p1c_' || v_suffix,
        '000000000000',
        'ЛР6 Неактивный кошелёк',
        'p1c_' || v_suffix || '@example.test',
        v_phone_inactive, 'test-only',
        current_date, 'P1C_' || v_suffix, '01'
    )
    returning user_id into v_user_inactive;

    -- Создаём договоры.
    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'P1_ACTIVE_' || v_suffix,
        v_user_active, current_date, 'regular', 'active'
    )
    returning contract_id into v_contract_active;

    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'P1_BLOCKED_' || v_suffix,
        v_user_blocked, current_date, 'regular', 'blocked'
    )
    returning contract_id into v_contract_blocked;

    insert into broker_contract (
        contract_number, user_id, opening_date,
        contract_type, status
    )
    values (
        'P1_INACTIVE_' || v_suffix,
        v_user_inactive, current_date, 'regular', 'active'
    )
    returning contract_id into v_contract_inactive;

    -- Создаём кошельки.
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
        v_contract_blocked, 300.00, 0, 'RUB', 'active'
    )
    returning wallet_id into v_wallet_blocked;

    insert into broker_wallet (
        broker_contract_id, balance,
        profit_loss, currency, status
    )
    values (
        v_contract_inactive, 300.00, 0, 'RUB', 'inactive'
    )
    returning wallet_id into v_wallet_inactive;

    -- Тестовые курсы.
    insert into exchange_rate (
        currency, valid_at, rate_to_rub
    )
    values
        ('USD', clock_timestamp(), 100.00000000),
        ('EUR', clock_timestamp(), 125.00000000);

    -- Тест 1. Покупаем 2 USD за 200 рублей.
    call proc_lab6_convert_currency(
        v_phone_active, 200.00, 'USD'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_active;

    v_success_usd_1 := v_conversion_id;

    insert into lab6_p1_expected
    values (
        '01: успешная покупка USD',
        v_conversion_id, 'success', null, 1
    );

    -- Тест 2. Недостаточно рублей.
    call proc_lab6_convert_currency(
        v_phone_active, 900.00, 'USD'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_active;

    insert into lab6_p1_expected
    values (
        '02: недостаточно рублей',
        v_conversion_id, 'rejected', 'insufficient_rub', 2
    );

    -- Тест 3. Отсутствует курс ZZZ.
    call proc_lab6_convert_currency(
        v_phone_active, 10.00, 'ZZZ'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_active;

    insert into lab6_p1_expected
    values (
        '03: отсутствует курс',
        v_conversion_id, 'rejected', 'rate_not_found', 3
    );

    -- Тест 4. Заблокированный договор.
    call proc_lab6_convert_currency(
        v_phone_blocked, 10.00, 'USD'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_blocked;

    insert into lab6_p1_expected
    values (
        '04: заблокированный договор',
        v_conversion_id, 'rejected', 'contract_inactive', 4
    );

    -- Тест 5. Неактивный кошелёк.
    call proc_lab6_convert_currency(
        v_phone_inactive, 10.00, 'USD'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_inactive;

    insert into lab6_p1_expected
    values (
        '05: неактивный кошелёк',
        v_conversion_id, 'rejected', 'wallet_inactive', 5
    );

    -- Тест 6. Нулевая сумма.
    call proc_lab6_convert_currency(
        v_phone_active, 0.00, 'USD'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_active;

    insert into lab6_p1_expected
    values (
        '06: нулевая сумма',
        v_conversion_id, 'rejected', 'invalid_amount', 6
    );

    -- Тест 7. Покупаем 2 EUR за 250 рублей.
    call proc_lab6_convert_currency(
        v_phone_active, 250.00, 'EUR'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_active;

    v_success_eur := v_conversion_id;

    insert into lab6_p1_expected
    values (
        '07: успешная покупка EUR',
        v_conversion_id, 'success', null, 7
    );

    -- Тест 8. Покупаем ещё 1 USD за 100 рублей.
    call proc_lab6_convert_currency(
        v_phone_active, 100.00, 'USD'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_active;

    v_success_usd_2 := v_conversion_id;

    insert into lab6_p1_expected
    values (
        '08: повторная покупка USD',
        v_conversion_id, 'success', null, 8
    );

    -- Тест 9. Пользователь не найден.
    call proc_lab6_convert_currency(
        v_phone_unknown, 10.00, 'USD'
    );

    select max(conversion_id) into v_conversion_id
    from currency_conversion
    where requested_phone = v_phone_unknown;

    insert into lab6_p1_expected
    values (
        '09: пользователь не найден',
        v_conversion_id, 'rejected', 'user_not_found', 9
    );

    -- Проверка количества тестов.
    select count(*) into v_bad_count
    from lab6_p1_expected;

    if v_bad_count <> 9 then
        raise exception 'Ожидалось 9 операций, получено %',
            v_bad_count;
    end if;

    -- Проверка статусов и причин отказа.
    select count(*) into v_bad_count
    from lab6_p1_expected e
    left join currency_conversion c
        on c.conversion_id = e.conversion_id
    where c.conversion_id is null
       or c.status is distinct from e.expected_status
       or c.rejection_reason is distinct from e.expected_reason;

    if v_bad_count <> 0 then
        raise exception 'Не совпали результаты % операций',
            v_bad_count;
    end if;

    -- Проверяем суммы и курсы успешных конвертаций.
    if not exists (
        select 1
        from currency_conversion
        where conversion_id = v_success_usd_1
          and rate_to_rub = 100.00000000
          and foreign_amount = 2.00000000
    ) then
        raise exception 'Неверный результат первой покупки USD';
    end if;

    if not exists (
        select 1
        from currency_conversion
        where conversion_id = v_success_eur
          and rate_to_rub = 125.00000000
          and foreign_amount = 2.00000000
    ) then
        raise exception 'Неверный результат покупки EUR';
    end if;

    if not exists (
        select 1
        from currency_conversion
        where conversion_id = v_success_usd_2
          and rate_to_rub = 100.00000000
          and foreign_amount = 1.00000000
    ) then
        raise exception 'Неверный результат повторной покупки USD';
    end if;

    -- Проверяем рублёвые балансы.
    if (select balance from broker_wallet
        where wallet_id = v_wallet_active) <> 450.00
       or
       (select balance from broker_wallet
        where wallet_id = v_wallet_blocked) <> 300.00
       or
       (select balance from broker_wallet
        where wallet_id = v_wallet_inactive) <> 300.00
    then
        raise exception 'Неверные итоговые рублёвые балансы';
    end if;

    -- Проверяем валютные активы в портфеле.
    raise notice 'Актив USD: %', v_asset_usd;
raise notice 'Договор: %', v_contract_active;

raise notice 'Фактические позиции портфеля: %',
    (
        select string_agg(
            format(
                'position_id=%s, asset_id=%s, quantity=%s',
                position_id, asset_id, quantity
            ),
            '; '
        )
        from portfolio_position
        where broker_contract_id = v_contract_active
    );

raise notice 'Ожидаемая сумма USD из истории: %',
    (
        select sum(foreign_amount)
        from currency_conversion
        where contract_id = v_contract_active
          and target_currency = 'USD'
          and status = 'success'
    );
    if not exists (
        select 1
        from portfolio_position
        where broker_contract_id = v_contract_active
          and asset_id = v_asset_usd
          and quantity = 3.00000000
    ) then
        raise exception 'В портфеле должно быть 3 USD';
    end if;

    if not exists (
        select 1
        from portfolio_position
        where broker_contract_id = v_contract_active
          and asset_id = v_asset_eur
          and quantity = 2.00000000
    ) then
        raise exception 'В портфеле должно быть 2 EUR';
    end if;

    -- Отказы не должны создавать валютные позиции.
    if exists (
        select 1
        from portfolio_position
        where broker_contract_id in (
            v_contract_blocked,
            v_contract_inactive
        )
    ) then
        raise exception 'Отклонённая операция создала позицию';
    end if;

    raise notice
        'Процедура №1: все 9 проверок успешно пройдены';
end;
$$;

select
    e.test_name,
    c.conversion_id,
    c.status as actual_status,
    c.rejection_reason as actual_reason,
    e.expected_status,
    e.expected_reason,
    case
        when c.status is not distinct from e.expected_status
         and c.rejection_reason is not distinct from e.expected_reason
        then 'PASS'
        else 'FAIL'
    end as test_result
from lab6_p1_expected e
join currency_conversion c
    on c.conversion_id = e.conversion_id
order by e.sort_order;

rollback;
