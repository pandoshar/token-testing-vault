# Первый запуск (удали этот файл перед публикацией)

```bash
cd token-vesting-vault
git init
forge install foundry-rs/forge-std OpenZeppelin/openzeppelin-contracts
forge build
forge test -vvv
forge coverage --report summary --no-match-coverage "(test|script)/"
```

Потом:
1. Вставь вывод coverage в README (там есть комментарий-заглушка).
2. Замени `<your-github-user>` в README на свой ник.
3. `git add . && git commit -m "VestingVault: implementation, tests, CI"`,
   создай публичный репозиторий `token-vesting-vault` и запушь.

## Локальные тестовые токены (anvil)

```bash
anvil          # терминал 1, не закрывать

# терминал 2:
forge script script/DeployLocal.s.sol --rpc-url http://127.0.0.1:8545 --broadcast
export VAULT=<адрес VestingVault из вывода>
forge script script/Status.s.sol --rpc-url http://127.0.0.1:8545

# перемотать время на 360 дней и посмотреть снова
cast rpc evm_increaseTime 31104000 && cast rpc evm_mine
forge script script/Status.s.sol --rpc-url http://127.0.0.1:8545

# забрать токены по расписанию 1 (ключ — первый из списка, который печатает anvil)
cast send $VAULT "release(uint256)" 1 --private-key <ключ anvil #0>
```

## Фронтенд (приложение в браузере)

```bash
anvil                                   # терминал 1
forge script script/DeployLocal.s.sol --rpc-url http://127.0.0.1:8545 --broadcast   # терминал 2
cd frontend && python3 -m http.server 5173                                         # терминал 3
```
Открой http://localhost:5173 → **Connect** (режим Local anvil, аккаунт #0 = владелец) →
вставь адрес VestingVault (или выбери файл `broadcast/DeployLocal.s.sol/31337/run-latest.json`) → **Load**.

Дальше всё мышкой: Mint / Send to vault, Create schedule (есть пресеты), Release, Revoke, Transfer,
кнопки «+1 day / +30 days / +1 year» перематывают время в anvil, по клику на строку — график вестинга.
Переключи аккаунт на #1…#9, чтобы посмотреть, как это выглядит для получателя.

Если anvil перезапускался — контракты исчезли, просто снова запусти DeployLocal.
