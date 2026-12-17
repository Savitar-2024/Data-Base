--Процедура 2. Совершение брокерской сделки
--Процедура предназначена для выполнения операций покупки или продажи финансовых инструментов пользователем брокерского сервиса.
--Процедура принимает идентификатор брокерского договора, тип операции (покупка либо продажа), идентификатор финансового инструмента и количество лотов.
--В процессе выполнения процедуры проверяется статус брокерского договора и активность брокерского кошелька.
--Далее определяется минимальный размер лота выбранного инструмента и рассчитывается общее количество приобретаемых или продаваемых единиц актива.
--Получается актуальная цена покупки или продажи инструмента на момент совершения операции.
--Если инструмент номинирован в иностранной валюте, выполняется автоматическая конвертация стоимости в рубли по текущему курсу валют.
--Для операции покупки дополнительно проверяется достаточность денежных средств на брокерском кошельке,
--а для операции продажи наличие у пользователя необходимого количества активов.
--После успешного прохождения всех проверок в системе формируется брокерская транзакция, в которой фиксируются параметры сделки, расчетная стоимость,
--используемый курс валюты и статус операции.
--Далее выполняется списание или зачисление средств и активов, после чего транзакция переводится в статус «успешно».
--При невозможности выполнения операции из-за нехватки средств, отсутствия активов,
--некорректного количества лотов либо закрытого договора операция отклоняется с обязательной фиксацией причины отказа.



begin;

-- Дополнительные поля истории сделок.
-- Если они уже существуют, повторно не создаются.
alter table broker_transaction
    add column if not exists execution_price numeric(18,2);

alter table broker_transaction
    add column if not exists applied_rate_to_rub numeric(20,8);

-- Удаляем старую реализацию процедуры.
-- Таблицы и данные при этом не удаляются.
drop procedure if exists
    proc_lab6_trade_security(bigint, text, bigint, integer);

create procedure proc_lab6_trade_security(
    p_contract_id bigint,
    p_operation_type text,
    p_asset_id bigint,
    p_lot_count integer
)
language plpgsql
as $$
declare
    v_operation text := lower(btrim(p_operation_type));
    v_now timestamptz := clock_timestamp();

    v_contract_status text;

    v_wallet_id bigint;
    v_wallet_status text;
    v_wallet_balance numeric(18,2);

    v_asset_type text;
    v_currency text;
    v_buy_price numeric(18,2);
    v_sell_price numeric(18,2);
    v_price numeric(18,2);
    v_lot_size integer;

    v_rate_id bigint;
    v_rate numeric(20,8);
    v_rate_time timestamptz;

    v_quantity numeric;
    v_total_rub numeric;

    v_position_id bigint;
    v_position_quantity numeric(24,8);

    v_transaction_id bigint;
    v_transaction_status text;
    v_transaction_reason text;

    v_reason text;
    v_success boolean := false;

begin
    <<trade_checks>>
    begin
        -- Проверка типа операции
        if v_operation is null
           or v_operation not in ('buy', 'sell')
        then
            v_reason := 'invalid_operation';
            exit trade_checks;
        end if;

        -- Проверка количества лотов
        if p_lot_count is null or p_lot_count <= 0 then
            v_reason := 'invalid_lot_count';
            exit trade_checks;
        end if;

        -- Поиск брокерского договора
        select status
        into v_contract_status
        from broker_contract
        where contract_id = p_contract_id
        for update;

        if not found then
            v_reason := 'contract_not_found';
            exit trade_checks;
        end if;

        if v_contract_status = 'blocked' then
            v_reason := 'contract_blocked';
            exit trade_checks;
        end if;

        if v_contract_status = 'closed' then
            v_reason := 'contract_closed';
            exit trade_checks;
        end if;

        if v_contract_status <> 'active' then
            v_reason := 'contract_inactive';
            exit trade_checks;
        end if;

        -- Поиск и блокировка брокерского кошелька
        select wallet_id, status, balance
        into
            v_wallet_id,
            v_wallet_status,
            v_wallet_balance
        from broker_wallet
        where broker_contract_id = p_contract_id
        for update;

        if not found then
            v_reason := 'wallet_not_found';
            exit trade_checks;
        end if;

        if v_wallet_status <> 'active' then
            v_reason := 'wallet_inactive';
            exit trade_checks;
        end if;

        -- Поиск финансового актива
        select
            asset_type,
            upper(btrim(currency)),
            buy_price,
            sell_price,
            min_lot_size
        into
            v_asset_type,
            v_currency,
            v_buy_price,
            v_sell_price,
            v_lot_size
        from asset
        where asset_id = p_asset_id
        for share;

        if not found then
            v_reason := 'asset_not_found';
            exit trade_checks;
        end if;

        -- Иностранную валюту обрабатывает процедура №1
        if v_asset_type = 'currency' then
            v_reason := 'currency_requires_conversion';
            exit trade_checks;
        end if;

        if v_lot_size is null or v_lot_size <= 0 then
            v_reason := 'invalid_lot_size';
            exit trade_checks;
        end if;

        -- Цена покупки или продажи
        if v_operation = 'buy' then
            v_price := v_buy_price;
        else
            v_price := v_sell_price;
        end if;

        if v_price is null or v_price <= 0 then
            v_reason := 'invalid_price';
            exit trade_checks;
        end if;

        -- Курс валюты
        if v_currency = 'RUB' then
            v_rate := 1.00000000;

        elsif v_currency ~ '^[A-Z]{3}$' then

            select
                exchange_rate_id,
                rate_to_rub,
                valid_at
            into
                v_rate_id,
                v_rate,
                v_rate_time
            from exchange_rate
            where currency = v_currency
              and valid_at <= v_now
            order by
                valid_at desc,
                exchange_rate_id desc
            limit 1
            for share;

            if not found then
                v_reason := 'rate_not_found';
                exit trade_checks;
            end if;

            if v_rate_time < v_now - interval '24 hours' then
                v_reason := 'rate_outdated';
                exit trade_checks;
            end if;

        else
            v_reason := 'invalid_asset_currency';
            exit trade_checks;
        end if;

        if v_rate is null or v_rate <= 0 then
            v_reason := 'invalid_rate';
            exit trade_checks;
        end if;

        -- Переводим количество лотов
        -- в количество единиц актива
        v_quantity := p_lot_count::numeric * v_lot_size;

        -- Полная стоимость сделки в рублях
        v_total_rub := round(
            v_quantity * v_price * v_rate,
            2
        );

        if v_total_rub <= 0 then
            v_reason := 'amount_too_small';
            exit trade_checks;
        end if;

        if v_total_rub > 9999999999999999.99 then
            v_reason := 'amount_out_of_range';
            exit trade_checks;
        end if;

        -- Создание брокерской транзакции.
        -- Первый триггер проверяет договор и кошелёк.
        insert into broker_transaction (
            wallet_id,
            asset_id,
            exchange_rate_id,
            operation_type,
            lot_count,
            calculated_value,
            instrument_currency,
            status,
            transaction_at,
            execution_price,
            applied_rate_to_rub
        )
        values (
            v_wallet_id,
            p_asset_id,
            v_rate_id,
            v_operation,
            p_lot_count,
            v_total_rub,
            v_currency,
            'pending',
            v_now,
            v_price,
            v_rate
        )
        returning
            broker_transaction_id,
            status,
            rejection_reason
        into
            v_transaction_id,
            v_transaction_status,
            v_transaction_reason;

        -- Обработка отказа триггера
        if v_transaction_status is distinct from 'pending' then
            v_reason := coalesce(
                v_transaction_reason,
                'trigger_rejected'
            );
            exit trade_checks;
        end if;

        -- Поиск текущей позиции
        select position_id, quantity
        into
            v_position_id,
            v_position_quantity
        from portfolio_position
        where broker_contract_id = p_contract_id
          and asset_id = p_asset_id
        for update;

        if v_operation = 'buy' then

            -- Проверка достаточности рублей
            if v_wallet_balance < v_total_rub then
                v_reason := 'insufficient_rub';
                exit trade_checks;
            end if;

            -- Проверка переполнения количества актива
            if coalesce(v_position_quantity, 0) + v_quantity
               > 9999999999999999.99999999
            then
                v_reason := 'position_overflow';
                exit trade_checks;
            end if;

            -- Списание рублей
            update broker_wallet
            set balance = balance - v_total_rub
            where wallet_id = v_wallet_id;

            -- Создание или увеличение портфельной позиции
            insert into portfolio_position (
                broker_contract_id,
                asset_id,
                quantity,
                last_recalculated_at
            )
            values (
                p_contract_id,
                p_asset_id,
                v_quantity,
                v_now
            )
            on conflict (broker_contract_id, asset_id)
            do update
            set
                quantity = portfolio_position.quantity
                           + excluded.quantity,
                last_recalculated_at =
                    excluded.last_recalculated_at
            returning position_id into v_position_id;

        else

            -- Проверка достаточности активов
            if v_position_id is null
               or v_position_quantity < v_quantity
            then
                v_reason := 'insufficient_lots';
                exit trade_checks;
            end if;

            -- Проверка переполнения рублёвого баланса
            if v_wallet_balance + v_total_rub
               > 9999999999999999.99
            then
                v_reason := 'wallet_balance_limit';
                exit trade_checks;
            end if;

            -- Списание активов из портфеля
            update portfolio_position
            set
                quantity = quantity - v_quantity,
                last_recalculated_at = v_now
            where position_id = v_position_id;

            -- Зачисление рублей
            update broker_wallet
            set balance = balance + v_total_rub
            where wallet_id = v_wallet_id;

        end if;

        v_success := true;

    end trade_checks;

    -- Обновление статуса брокерской транзакции
    if v_transaction_id is not null
       and v_transaction_status = 'pending'
    then
        update broker_transaction
        set
            status = case
                when v_success then 'success'
                else 'rejected'
            end,
            rejection_reason = case
                when v_success then null
                else v_reason
            end,
            position_id = case
                when v_success then v_position_id
                else null
            end
        where broker_transaction_id = v_transaction_id;
    end if;

    -- Сохранение результата запроса в журнале
    insert into broker_trade_request (
        contract_id_input,
        asset_id_input,
        operation_type,
        lot_count,
        wallet_id,
        broker_transaction_id,
        execution_price,
        lot_size,
        calculated_value_rub,
        exchange_rate_id,
        rate_to_rub,
        status,
        rejection_reason
    )
    values (
        p_contract_id,
        p_asset_id,
        p_operation_type,
        p_lot_count,
        v_wallet_id,
        v_transaction_id,
        v_price,
        v_lot_size,
        v_total_rub,
        v_rate_id,
        v_rate,
        case
            when v_success then 'success'
            else 'rejected'
        end,
        case
            when v_success then null
            else v_reason
        end
    );

    if v_success then
        raise notice
            'Сделка выполнена: %, актив %, % лотов, сумма % RUB',
            v_operation,
            p_asset_id,
            p_lot_count,
            v_total_rub;
    else
        raise notice 'Сделка отклонена: %', v_reason;
    end if;
end;
$$;

commit;

















