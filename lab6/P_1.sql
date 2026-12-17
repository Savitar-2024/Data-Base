--Процедура 1. Конвертация денежных средств по номеру телефона
--Процедура предназначена для перевода денежных средств пользователя из рублевого брокерского кошелька в выбранную иностранную валюту по актуальному курсу.
--Процедура принимает номер телефона пользователя, сумму перевода в рублях и код целевой валюты.
--На основании номера телефона определяется пользователь брокерского сервиса и связанный с ним активный брокерский договор.
--Проверяется, что договор находится в статусе «активен», а брокерский кошелек доступен для операций.
--Далее выполняется проверка достаточности средств на рублевом кошельке.
--После этого определяется актуальный курс выбранной валюты по отношению к рублю на момент выполнения операции.
--На основании курса рассчитывается итоговая сумма в валюте.
--В системе формируется запись о валютной конвертации с фиксацией использованного курса, даты и времени операции.
--Рублевый баланс брокерского кошелька уменьшается на сумму перевода, а валютный баланс увеличивается на рассчитанное значение.
--В случае отсутствия курса валюты, недостаточности средств либо неактивного договора операция отменяется,
--а в системе фиксируется отклонённая операция с указанием причины.



-- История валютных конвертаций
create table if not exists currency_conversion (
    conversion_id bigint generated always as identity
        primary key,

    requested_phone text,
    user_id bigint references app_user(user_id),
    contract_id bigint references broker_contract(contract_id),
    wallet_id bigint references broker_wallet(wallet_id),

    rub_amount numeric(18,2),
    target_currency text,

    exchange_rate_id bigint
        references exchange_rate(exchange_rate_id),

    rate_to_rub numeric(20,8),
    foreign_amount numeric(24,8),

    status text not null,
    rejection_reason text,

    created_at timestamptz not null
        default clock_timestamp(),

    constraint chk_conversion_status
        check (status in ('success', 'rejected'))
);



create or replace procedure proc_lab6_convert_currency(
    p_phone text,
    p_amount_rub numeric,
    p_target_currency text
)
language plpgsql
as $$
declare
    v_currency text := upper(btrim(p_target_currency));
    v_operation_time timestamptz := clock_timestamp();

    v_user_id bigint;
    v_user_count integer;

    v_contract_id bigint;
    v_contract_count integer;
    v_contract_status text;

    v_wallet_id bigint;
    v_wallet_status text;
    v_rub_balance numeric(18,2);

    v_asset_id bigint;

    v_rate_id bigint;
    v_rate numeric(20,8);
    v_rate_time timestamptz;
    v_foreign_amount numeric(24,8);

    v_reason text;

begin
    <<validation>>
    begin
        -- Проверка параметров.
        if p_phone is null or btrim(p_phone) = '' then
            v_reason := 'invalid_phone';
            exit validation;
        end if;

        if p_amount_rub is null
           or p_amount_rub <= 0
           or p_amount_rub <> round(p_amount_rub, 2)
           or p_amount_rub > 9999999999999999.99
        then
            v_reason := 'invalid_amount';
            exit validation;
        end if;

        if v_currency is null
           or v_currency !~ '^[A-Z]{3}$'
           or v_currency = 'RUB'
        then
            v_reason := 'invalid_currency';
            exit validation;
        end if;

        -- Поиск пользователя по телефону.
        select count(*), min(user_id)
          into v_user_count, v_user_id
          from app_user
         where phone = p_phone;

        if v_user_count = 0 then
            v_reason := 'user_not_found';
            exit validation;
        end if;

        if v_user_count > 1 then
            v_user_id := null;
            v_reason := 'multiple_users';
            exit validation;
        end if;

        -- Поиск активного договора.
        select count(*), min(contract_id)
          into v_contract_count, v_contract_id
          from broker_contract
         where user_id = v_user_id
           and status = 'active';

        if v_contract_count = 0 then
            if exists (
                select 1
                from broker_contract
                where user_id = v_user_id
            ) then
                v_reason := 'contract_inactive';
            else
                v_reason := 'contract_not_found';
            end if;

            exit validation;
        end if;

        if v_contract_count > 1 then
            v_contract_id := null;
            v_reason := 'multiple_active_contracts';
            exit validation;
        end if;

        -- Проверяем договор и кошелёк.
        select bc.status,
               bw.wallet_id,
               bw.status,
               bw.balance
          into v_contract_status,
               v_wallet_id,
               v_wallet_status,
               v_rub_balance
          from broker_contract bc
          join broker_wallet bw
            on bw.broker_contract_id = bc.contract_id
         where bc.contract_id = v_contract_id
         for update of bc, bw;

        if not found then
            v_reason := 'wallet_not_found';
            exit validation;
        end if;

        if v_contract_status <> 'active' then
            v_reason := 'contract_inactive';
            exit validation;
        end if;

        if v_wallet_status <> 'active' then
            v_reason := 'wallet_inactive';
            exit validation;
        end if;

        if v_rub_balance < p_amount_rub then
            v_reason := 'insufficient_rub';
            exit validation;
        end if;

        -- Получаем последний доступный курс валюты.
        select exchange_rate_id,
               rate_to_rub,
               valid_at
          into v_rate_id,
               v_rate,
               v_rate_time
          from exchange_rate
         where currency = v_currency
           and valid_at <= v_operation_time
         order by valid_at desc, exchange_rate_id desc
         limit 1
         for share;

        if not found then
            v_reason := 'rate_not_found';
            exit validation;
        end if;

        if v_rate_time < v_operation_time - interval '24 hours' then
            v_reason := 'rate_outdated';
            exit validation;
        end if;

        -- Находим валюту как финансовый актив.
        -- Например: USD -> USDRUB, EUR -> EURRUB.
        select asset_id
          into v_asset_id
          from asset
         where asset_code = v_currency || 'RUB'
           and asset_type = 'currency'
           and currency = 'RUB';

        if not found then
            v_reason := 'asset_not_found';
            exit validation;
        end if;

        -- Рассчитываем количество валютных единиц.
        v_foreign_amount := round(
            p_amount_rub / v_rate,
            8
        );

        if v_foreign_amount <= 0 then
            v_reason := 'conversion_too_small';
            exit validation;
        end if;

        -- Списываем рубли с брокерского кошелька.
        update broker_wallet
           set balance = balance - p_amount_rub
         where wallet_id = v_wallet_id;

        -- Зачисляем иностранную валюту
        -- как актив в инвестиционный портфель.
        insert into portfolio_position (
            broker_contract_id,
            asset_id,
            quantity,
            last_recalculated_at
        )
        values (
            v_contract_id,
            v_asset_id,
            v_foreign_amount,
            v_operation_time
        )
        on conflict (broker_contract_id, asset_id)
        do update
           set quantity =
                   portfolio_position.quantity
                   + excluded.quantity,
               last_recalculated_at =
                   excluded.last_recalculated_at;

        -- Сохраняем успешную конвертацию.
        insert into currency_conversion (
            requested_phone,
            user_id,
            contract_id,
            wallet_id,
            rub_amount,
            target_currency,
            exchange_rate_id,
            rate_to_rub,
            foreign_amount,
            status,
            rejection_reason
        )
        values (
            p_phone,
            v_user_id,
            v_contract_id,
            v_wallet_id,
            p_amount_rub,
            v_currency,
            v_rate_id,
            v_rate,
            v_foreign_amount,
            'success',
            null
        );

        raise notice
            'Конвертация успешна: % RUB -> % %',
            p_amount_rub, v_foreign_amount, v_currency;

        return;
    end validation;

    -- Сохраняем отклонённую операцию.
    insert into currency_conversion (
        requested_phone,
        user_id,
        contract_id,
        wallet_id,
        rub_amount,
        target_currency,
        status,
        rejection_reason
    )
    values (
        p_phone,
        v_user_id,
        v_contract_id,
        v_wallet_id,
        p_amount_rub,
        v_currency,
        'rejected',
        v_reason
    );

    raise notice 'Конвертация отклонена: %', v_reason;
end;
$$;
