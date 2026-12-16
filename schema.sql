-- E1 Пользователь
create table app_user (
    user_id bigint generated always as identity primary key,
    bank_client_id text not null unique,
    snils text not null unique,
    inn text not null,
    full_name text not null,
    email text not null,
    phone text not null,
    password_hash text not null,
    registration_date date not null,
    passport_series text not null,
    passport_number text not null,

    constraint uq_user_passport
        unique (passport_series, passport_number)
);

-- E6 Тариф карты
create table card_tariff (
    tariff_id bigint generated always as identity primary key,
    tariff_name text not null unique,
    service_conditions text not null,
    annual_service_cost numeric(18,2) not null,
    card_type text not null,
    interest_rate numeric(5,2) not null,
    currency text not null,

    constraint chk_tariff_service_cost
        check (annual_service_cost >= 0),

    constraint chk_tariff_interest_rate
        check (interest_rate >= 0),

    constraint chk_tariff_card_type
        check (card_type in ('debit', 'credit')),

    constraint chk_tariff_currency
        check (currency = 'RUB')
);

-- E2 Брокерский договор
create table broker_contract (
    contract_id bigint generated always as identity primary key,
    contract_number text not null unique,
    user_id bigint not null,
    opening_date date not null,
    closing_date date,
    contract_type text not null,
    status text not null,

    constraint fk_broker_contract_user
        foreign key (user_id)
        references app_user(user_id)
        on delete restrict
        on update cascade,

    constraint chk_broker_contract_dates
        check (closing_date is null or closing_date >= opening_date),

    constraint chk_broker_contract_status
        check (status in ('active', 'blocked', 'closed')),

    constraint chk_broker_contract_type
        check (contract_type in ('regular', 'iis'))
);

-- E11 Биржа
create table stock_exchange (
    exchange_id bigint generated always as identity primary key,
    exchange_name text not null
);

-- E10 Курс валют
create table exchange_rate (
    exchange_rate_id bigint generated always as identity primary key,
    currency text not null,
    valid_at timestamptz not null,
    rate_to_rub numeric(20,8) not null,

    constraint uq_exchange_rate_currency_valid_at
        unique (currency, valid_at),

    constraint chk_exchange_rate_positive
        check (rate_to_rub > 0)
);

-- E4 Карта
create table bank_card (
    card_id bigint generated always as identity primary key,
    card_number char(12) not null unique,
    user_id bigint not null,
    bank_account_number text not null,
    card_type text not null,
    cvv char(3) not null,

    constraint fk_bank_card_user
        foreign key (user_id)
        references app_user(user_id)
        on delete restrict
        on update cascade,

    constraint chk_bank_card_type
        check (card_type in ('debit', 'credit'))
);

-- E5 Договор обслуживания карты
create table card_service_contract (
    service_contract_id bigint generated always as identity primary key,
    card_id bigint not null unique,
    tariff_id bigint not null,
    conclusion_date date not null,
    closing_date date,

    constraint fk_service_contract_card
        foreign key (card_id)
        references bank_card(card_id)
        on delete restrict
        on update cascade,

    constraint fk_service_contract_tariff
        foreign key (tariff_id)
        references card_tariff(tariff_id)
        on delete restrict
        on update cascade,

    constraint chk_service_contract_dates
        check (
            closing_date is null
            or closing_date >= conclusion_date
        )
);

-- E3 Брокерский кошелёк
create table broker_wallet (
    wallet_id bigint generated always as identity primary key,
    broker_contract_id bigint not null unique,
    balance numeric(18,2) not null,
    profit_loss numeric(18,2) not null,
    currency text not null,
    status text not null,

    constraint fk_broker_wallet_contract
        foreign key (broker_contract_id)
        references broker_contract(contract_id)
        on delete restrict
        on update cascade,

    constraint chk_broker_wallet_balance
        check (balance >= 0),

    constraint chk_broker_wallet_currency
        check (currency = 'RUB'),

    constraint chk_broker_wallet_status
        check (status in ('active', 'inactive'))
);

-- E8 Финансовый актив
create table asset (
    asset_id bigint generated always as identity primary key,
    asset_code text not null unique,
    exchange_id bigint,
    asset_name text not null,
    asset_type text not null,
    currency text not null,
    buy_price numeric(18,2),
    sell_price numeric(18,2),
    min_lot_size int,

    constraint fk_asset_exchange
        foreign key (exchange_id)
        references stock_exchange(exchange_id)
        on delete restrict
        on update cascade,

    constraint chk_asset_buy_price
        check (buy_price > 0),

    constraint chk_asset_sell_price
        check (sell_price > 0),

    constraint chk_asset_min_lot_size
        check (min_lot_size > 0),

    constraint chk_asset_required_fields
        check (
            asset_type = 'currency'
            or (
                exchange_id is not null
                and buy_price is not null
                and sell_price is not null
                and min_lot_size is not null
            )
        )
);

-- E12 Позиция портфеля
create table portfolio_position (
    position_id bigint generated always as identity primary key,
    broker_contract_id bigint not null,
    asset_id bigint,
    quantity numeric(24,8) not null,
    last_recalculated_at timestamptz not null,

    constraint fk_portfolio_position_contract
        foreign key (broker_contract_id)
        references broker_contract(contract_id)
        on delete restrict
        on update cascade,

    constraint fk_portfolio_position_asset
        foreign key (asset_id)
        references asset(asset_id),

    constraint chk_portfolio_position_quantity
        check (quantity >= 0)
);

create unique index uq_portfolio_position_contract_asset
    on portfolio_position (broker_contract_id, asset_id);

-- E7 Банковская транзакция
create table bank_transaction (
    bank_transaction_id bigint generated always as identity primary key,
    wallet_id bigint not null,
    card_id bigint not null,
    direction text not null,
    amount numeric(12,2) not null,
    transaction_at timestamptz not null,
    status text not null,
    rejection_reason text,

    constraint fk_bank_transaction_wallet
        foreign key (wallet_id)
        references broker_wallet(wallet_id)
        on delete restrict
        on update cascade,

    constraint fk_bank_transaction_card
        foreign key (card_id)
        references bank_card(card_id)
        on delete restrict
        on update cascade,

    constraint chk_bank_transaction_direction
        check (direction in ('card_to_wallet', 'wallet_to_card')),

    constraint chk_bank_transaction_amount
        check (amount > 0)
);

-- E9 Брокерская транзакция
create table broker_transaction (
    broker_transaction_id bigint generated always as identity primary key,
    wallet_id bigint not null,
    asset_id bigint not null,
    position_id bigint,
    exchange_rate_id bigint,
    operation_type text not null,
    lot_count int not null,
    calculated_value numeric(18,2) not null,
    instrument_currency text not null,
    status text not null,
    transaction_at timestamptz not null,
    rejection_reason text,
    execution_price numeric(18,2),
    applied_rate_to_rub numeric(20,8),

    constraint fk_broker_transaction_wallet
        foreign key (wallet_id)
        references broker_wallet(wallet_id)
        on delete restrict
        on update cascade,

    constraint fk_broker_transaction_asset
        foreign key (asset_id)
        references asset(asset_id)
        on delete restrict
        on update cascade,

    constraint fk_broker_transaction_position
        foreign key (position_id)
        references portfolio_position(position_id)
        on delete restrict
        on update cascade,

    constraint fk_broker_transaction_exchange_rate
        foreign key (exchange_rate_id)
        references exchange_rate(exchange_rate_id)
        on delete restrict
        on update cascade,

    constraint chk_broker_transaction_lot_count
        check (lot_count > 0),

    constraint chk_broker_transaction_calculated_value
        check (calculated_value > 0)
);

-- Тип объекта аудита
create type audit_entity_type as enum (
    'app_user',
    'broker_contract',
    'broker_wallet',
    'bank_card',
    'card_service_contract',
    'card_tariff',
    'bank_transaction',
    'asset',
    'broker_transaction',
    'exchange_rate',
    'stock_exchange',
    'portfolio_position'
);

-- E13 Запись аудита
create table audit_log (
    audit_id bigint generated always as identity primary key,
    actor_user_id bigint not null,
    target_type audit_entity_type not null,
    target_entity_id bigint not null,
    event_at timestamptz not null,
    action_type text not null,
    old_value text,
    new_value text,

    constraint fk_audit_log_actor
        foreign key (actor_user_id)
        references app_user(user_id)
        on delete restrict
        on update cascade
);






