# Meth

Because doing Ethereum is just as bad as doing meth.

Stateless Ethereum primitives: JSON-RPC client, ERC-20 token operations, address generation, deposit watching, and transaction building. Products depend on Meth for Ethereum chain interactions.

## Installation

Add `meth` to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:meth, path: "../meth"}
  ]
end
```

## Overview

```
┌─────────────────────────────────────────────────────────────────┐
│                            meth                                 │
│                                                                 │
│  ┌───────────────┐  ┌──────────────┐  ┌──────────────────────┐  │
│  │    Client     │  │   Address    │  │       ERC20          │  │
│  │ (JSON-RPC)    │  │ (HD derive)  │  │  (transfer/balance)  │  │
│  └───────────────┘  └──────────────┘  └──────────────────────┘  │
│                                                                 │
│  ┌───────────────┐  ┌──────────────┐  ┌──────────────────────┐  │
│  │    Poller     │  │  TxBuilder   │  │        Gas           │  │
│  │(deposit watch)│  │(build+sign)  │  │   (estimation)       │  │
│  └───────────────┘  └──────────────┘  └──────────────────────┘  │
│                                                                 │
│  (Stateless — app manages persistence and lifecycle)            │
└─────────────────────────────────────────────────────────────────┘
```

## Modules

| Module | Purpose |
|--------|---------|
| `Meth.Client` | Ethereum JSON-RPC client (eth_call, eth_getBalance, eth_sendRawTransaction, etc.) |
| `Meth.Address` | HD address derivation for unique deposit addresses per user |
| `Meth.ERC20` | ERC-20 transfer event parsing, balance queries, transfer encoding |
| `Meth.ERC20.USDT` | USDt-specific: contract address, decimals, freeze detection |
| `Meth.Poller` | GenServer watching for ERC-20 transfers, confirms deposits |
| `Meth.TxBuilder` | Build and sign ERC-20 transfer transactions for withdrawals |
| `Meth.Gas` | Gas price estimation and fee calculation |

## Usage

### JSON-RPC Client

```elixir
alias Meth.Client

# Get ETH balance
{:ok, balance} = Client.get_balance(rpc_url, address)

# Get ERC-20 token balance
{:ok, balance} = Client.call(rpc_url, contract, "balanceOf(address)", [address])

# Send raw transaction
{:ok, tx_hash} = Client.send_raw_transaction(rpc_url, signed_tx)
```

### ERC-20 Operations

```elixir
alias Meth.ERC20

# Parse transfer event logs
transfers = ERC20.parse_transfer_logs(logs)

# Encode a transfer call
calldata = ERC20.encode_transfer(to_address, amount)

# Check USDt balance
{:ok, balance} = ERC20.USDT.balance_of(rpc_url, address)
```

### Deposit Watching

```elixir
# App starts the poller with callback
{:ok, _pid} = Meth.Poller.start_link(
  rpc_url: "http://localhost:8545",
  contract: Meth.ERC20.USDT.contract_address(),
  watched_addresses: ["0x..."],
  on_deposit: fn transfer -> MyApp.handle_deposit(transfer) end,
  confirmations: 12,
  poll_interval_ms: 15_000
)
```

## Development

### Pre-commit hook

```bash
git config core.hooksPath hooks
```

### Testing

```bash
mix test
mix credo --strict
mix format --check-formatted
mix dialyzer
```

## Dependencies

```elixir
defp deps do
  [
    {:jason, "~> 1.4"},
    {:finch, "~> 0.19"},
    {:telemetry, "~> 1.3"}
  ]
end
```

## License

MIT
