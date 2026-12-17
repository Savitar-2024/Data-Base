import hashlib
import random
from datetime import date, datetime, timedelta, timezone
from getpass import getpass

import psycopg
from faker import Faker


random.seed(1)
Faker.seed(1)
fake = Faker('ru_RU')
now = datetime.now(timezone.utc)
current_month = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
previous_month = (current_month - timedelta(days=1)).replace(day=1)


def add(cur, table, key, **values):
    columns = ', '.join(values)
    params = ', '.join(['%s'] * len(values))
    cur.execute(
        f'insert into {table} ({columns}) values ({params}) returning {key}',
        tuple(values.values()),
    )
    return cur.fetchone()[0]


with psycopg.connect(
    dbname=input('Название базы: '),
    host='localhost',
    port=5432,
    user='postgres',
    password=getpass('Пароль PostgreSQL: '),
) as conn:
    with conn.cursor() as cur:
        cur.execute('select count(*) from app_user')
        if cur.fetchone()[0]:
            raise RuntimeError('База уже заполнена')
        cur.execute('select count(*) from asset')
        if cur.fetchone()[0] != 15:
            raise RuntimeError('Сначала надо выполнить seed.sql на пустой схеме.')

        users = []
        for i in range(1, 81):
            registered = date(2023, 1 + i % 2, 1 + i % 20)
            user_id = add(
                cur, 'app_user', 'user_id',
                bank_client_id=f'CLIENT-{i:05d}',
                snils=f'{10000000000 + i:011d}',
                inn=f'{770000000000 + i:012d}',
                full_name=fake.name(),
                email=f'client{i}@example.org',
                phone=fake.phone_number(),
                password_hash=hashlib.sha256(fake.password().encode()).hexdigest(),
                registration_date=registered,
                passport_series='4500',
                passport_number=f'{i:06d}',
            )
            users.append((user_id, registered))

        cur.execute('select tariff_name, tariff_id from card_tariff')
        tariffs = dict(cur.fetchall())
        cur.execute('select exchange_name, exchange_id from stock_exchange')
        exchanges = dict(cur.fetchall())

        months = [(2024, m) for m in range(1, 13)]
        months += [(previous_month.year, previous_month.month),
                   (current_month.year, current_month.month)]
        rates = {}
        for year, month in dict.fromkeys(months):
            for currency, rub in [('RUB', 1), ('USD', 90), ('EUR', 100)]:
                rate_id = add(
                    cur, 'exchange_rate', 'exchange_rate_id',
                    currency=currency,
                    valid_at=datetime(year, month, 1, tzinfo=timezone.utc),
                    rate_to_rub=rub,
                )
                rates[(year, month, currency)] = (rate_id, rub)

        fresh_rate_ids = []
        for currency, rub in [('RUB', 1), ('USD', 90), ('EUR', 100)]:
            if now != current_month:
                fresh_rate_ids.append(add(
                    cur, 'exchange_rate', 'exchange_rate_id',
                    currency=currency, valid_at=now, rate_to_rub=rub,
                ))

        contracts, cards, services, wallets = [], [], [], []
        bank_transactions, broker_transactions, positions = [], [], []
        card_number = 0

        for i, (user_id, registered) in enumerate(users, start=1):
            opened = date(2023, 3 + i % 6, 1 + i % 20)
            closed = date(2025, 6 + (i - 69) % 6, 10) if i >= 69 else None
            contract_id = add(
                cur, 'broker_contract', 'contract_id',
                contract_number=f'BR-{i:05d}',
                user_id=user_id,
                opening_date=opened,
                closing_date=closed,
                contract_type='iis' if i <= 20 or i % 3 == 0 else 'regular',
                status='closed' if closed else 'active',
            )
            contracts.append(contract_id)

            user_cards = {}
            for card_type in (['debit', 'credit'] if i <= 25 else ['debit']):
                card_number += 1
                card_id = add(
                    cur, 'bank_card', 'card_id',
                    card_number=f'{700000000000 + card_number:012d}',
                    user_id=user_id,
                    bank_account_number=f'40817810{card_number:012d}',
                    card_type=card_type,
                    cvv=f'{random.randint(0, 999):03d}',
                )
                cards.append(card_id)
                user_cards[card_type] = card_id
                tariff = ('Кредитный' if card_type == 'credit'
                          else 'Дебетовый Премиум' if i <= 20 or i % 4 == 0
                          else 'Дебетовый')
                services.append(add(
                    cur, 'card_service_contract', 'service_contract_id',
                    card_id=card_id,
                    tariff_id=tariffs[tariff],
                    conclusion_date=registered,
                    closing_date=None,
                ))

            wallet_id = add(
                cur, 'broker_wallet', 'wallet_id',
                broker_contract_id=contract_id,
                balance=0,
                profit_loss=0,
                currency='RUB',
                status='inactive' if closed else 'active',
            )
            wallets.append({
                'i': i, 'id': wallet_id, 'contract': contract_id,
                'debit_card': user_cards['debit'],
                'active': closed is None, 'balance': 0, 'profit': 0,
            })

        cur.execute("""
            select a.asset_id, a.asset_type, e.exchange_name,
                   a.currency, a.buy_price, a.sell_price, a.min_lot_size
            from asset a
            left join stock_exchange e on e.exchange_id = a.exchange_id
            order by a.asset_id
        """)
        assets = [
            dict(zip(('id', 'type', 'exchange', 'currency', 'buy', 'sell', 'lot'), row))
            for row in cur.fetchall()
        ]
        securities = [a for a in assets if a['type'] in ('stock', 'bond')]

        def bank_payment(wallet, amount, at):
            bank_transactions.append(add(
                cur, 'bank_transaction', 'bank_transaction_id',
                wallet_id=wallet['id'],
                card_id=wallet['debit_card'],
                direction='card_to_wallet',
                amount=amount,
                transaction_at=at,
                status='completed',
            ))
            wallet['balance'] += amount

        holdings = {}

        def deal(wallet, sec, operation, lots, at, status='executed'):
            rate_id, rate = rates[(at.year, at.month, sec['currency'])]
            amount = lots * sec['lot'] * sec[operation] * rate
            pair = (wallet['id'], sec['id'])
            position_id = None
            if status == 'executed':
                if pair not in holdings:
                    position_id = add(
                        cur, 'portfolio_position', 'position_id',
                        broker_contract_id=wallet['contract'],
                        asset_id=sec['id'],
                        quantity=0,
                        last_recalculated_at=at,
                    )
                    holdings[pair] = [position_id, 0]
                    positions.append(position_id)
                position_id = holdings[pair][0]

            broker_transactions.append(add(
                cur, 'broker_transaction', 'broker_transaction_id',
                wallet_id=wallet['id'],
                asset_id=sec['id'],
                position_id=position_id,
                exchange_rate_id=None if sec['currency'] == 'RUB' else rate_id,
                operation_type=operation,
                lot_count=lots,
                calculated_value=amount,
                instrument_currency=sec['currency'],
                status=status,
                transaction_at=at,
                rejection_reason=None if status == 'executed' else 'test_rejection',
                execution_price=sec[operation] if status == 'executed' else None,
                applied_rate_to_rub=rate if status == 'executed' else None,
            ))
            if status == 'executed':
                holdings[pair][1] += lots * sec['lot'] if operation == 'buy' else -lots * sec['lot']
                wallet['balance'] += amount if operation == 'sell' else -amount
                if operation == 'sell':
                    wallet['profit'] += lots * sec['lot'] * (sec['sell'] - sec['buy']) * rate
                cur.execute(
                    'update portfolio_position set quantity=%s, '
                    'last_recalculated_at=greatest(last_recalculated_at, %s) where position_id=%s',
                    (holdings[pair][1], at, position_id),
                )

        for wallet in wallets:
            bank_payment(wallet, 3_000_000, datetime(2023, 9, 5, 12, tzinfo=timezone.utc))

        for month in range(1, 13):
            for wallet in wallets:
                sec = random.choice(securities)
                deal(wallet, sec, 'buy', 3,
                     datetime(2024, month, 5, 12, tzinfo=timezone.utc))
                deal(wallet, sec, 'sell', 2,
                     datetime(2024, month, 18, 12, tzinfo=timezone.utc))
            for market in exchanges:
                sec = random.choice([s for s in securities if s['exchange'] == market])
                deal(random.choice(wallets), sec, 'buy', 1,
                     datetime(2024, month, 23, 12, tzinfo=timezone.utc), 'failed')

        active = [w for w in wallets if w['active']]
        for wallet in active:
            bank_payment(wallet, 100_000,
                         now - timedelta(days=random.randint(0, 5)))
            if wallet['i'] <= 8:
                continue

            for period in (previous_month, current_month):
                for j in range(2):
                    sec = random.choice(securities)
                    if period == previous_month:
                        bought_at = datetime(period.year, period.month,
                                             7 + j * 8, 12, tzinfo=timezone.utc)
                        sold_at = bought_at + timedelta(days=2)
                    else:
                        sold_at = now - timedelta(days=random.randint(
                            0, max(0, min(5, (now - current_month).days))))
                        bought_at = sold_at - timedelta(minutes=5)
                        if bought_at < current_month:
                            bought_at = sold_at
                    deal(wallet, sec, 'buy', 2, bought_at)
                    if j == 1:
                        deal(wallet, sec, 'sell', 1, sold_at)

        for period in (previous_month, current_month):
            for market in exchanges:
                sec = random.choice([s for s in securities if s['exchange'] == market])
                at = (datetime(period.year, period.month, 20, 12, tzinfo=timezone.utc)
                      if period == previous_month else now)
                deal(random.choice(active[8:]), sec, 'buy', 1, at, 'failed')

        for wallet in wallets:
            cur.execute(
                'update broker_wallet set balance=%s, profit_loss=%s where wallet_id=%s',
                (wallet['balance'], wallet['profit'], wallet['id']),
            )

        targets = {
            'app_user': [u for u, _ in users],
            'broker_contract': contracts,
            'broker_wallet': [w['id'] for w in wallets],
            'bank_card': cards,
            'card_service_contract': services,
            'card_tariff': list(tariffs.values()),
            'bank_transaction': bank_transactions,
            'asset': [a['id'] for a in assets],
            'broker_transaction': broker_transactions,
            'exchange_rate': [rate_id for rate_id, _ in rates.values()] + fresh_rate_ids,
            'stock_exchange': list(exchanges.values()),
            'portfolio_position': positions,
        }
        for target_type in list(targets) + random.choices(list(targets), k=138):
            action = random.choice(['create', 'update'])
            add(
                cur, 'audit_log', 'audit_id',
                actor_user_id=random.choice(users)[0],
                target_type=target_type,
                target_entity_id=random.choice(targets[target_type]),
                event_at=now - timedelta(days=random.randint(0, 4)),
                action_type=action,
                old_value=None if action == 'create' else fake.sentence(),
                new_value=fake.sentence(),
            )
