begin;

insert into card_tariff (tariff_name, service_conditions, annual_service_cost, card_type, interest_rate, currency)
values
    ('Дебетовый', 'Стандартные условия', 0, 'debit', 0, 'RUB'),
    ('Дебетовый Премиум', 'Стандартные условия', 3000, 'debit', 0, 'RUB'),
    ('Кредитный', 'Стандартные условия', 1500, 'credit', 25, 'RUB');

insert into stock_exchange (exchange_name)
values ('Московская биржа'), ('NASDAQ'), ('NYSE'), ('XETRA');

insert into asset (asset_code, asset_name, asset_type, exchange_id, currency, buy_price, sell_price, min_lot_size)
values
    ('SBER', 'Сбербанк', 'stock', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 310, 315, 10),
    ('GAZP', 'Газпром', 'stock', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 155, 158, 10),
    ('LKOH', 'Лукойл', 'stock', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 6700, 6800, 1),
    ('ROSN', 'Роснефть', 'stock', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 540, 550, 10),
    ('AAPL', 'Apple', 'stock', (select exchange_id from stock_exchange where exchange_name = 'NASDAQ'), 'USD', 210, 215, 1),
    ('MSFT', 'Microsoft', 'stock', (select exchange_id from stock_exchange where exchange_name = 'NASDAQ'), 'USD', 420, 425, 1),
    ('KO', 'Coca-Cola', 'stock', (select exchange_id from stock_exchange where exchange_name = 'NYSE'), 'USD', 65, 67, 1),
    ('SAP', 'SAP', 'stock', (select exchange_id from stock_exchange where exchange_name = 'XETRA'), 'EUR', 175, 180, 1),
    ('OFZ26238', 'ОФЗ 26238', 'bond', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 1000, 1005, 1),
    ('OFZ26240', 'ОФЗ 26240', 'bond', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 990, 995, 1),
    ('SBERBOND', 'Облигации Сбера', 'bond', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 1010, 1015, 1),
    ('TBOND', 'US Treasury Bond', 'bond', (select exchange_id from stock_exchange where exchange_name = 'NYSE'), 'USD', 99, 100, 1),
    ('BUND10', 'German Bund', 'bond', (select exchange_id from stock_exchange where exchange_name = 'XETRA'), 'EUR', 100, 101, 1),
    ('USDRUB', 'Доллар США', 'currency', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 92, 93, 100),
    ('EURRUB', 'Евро', 'currency', (select exchange_id from stock_exchange where exchange_name = 'Московская биржа'), 'RUB', 102, 103, 100);

commit;

