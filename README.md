# Meth

Because doing Ethereum is just as bad as doing meth.

Stateless Ethereum primitives: JSON-RPC client, ERC-20 token operations, deposit watching, gas estimation, and transaction building. Products depend on Meth for all Ethereum chain interactions.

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
│  │    Client     │  │    ERC20     │  │     ERC20.USDT       │  │
│  │ (JSON-RPC)    │  │ (encode/     │  │  (contract, format,  │  │
│  │               │  │  parse/query)│  │   freeze detection)  │  │
│  └───────┬───────┘  └─────┬────────┘  └──────────┬───────────┘  │
│          │                │                      │              │
│  ┌───────┴───────┐  ┌─────┴────────┐  ┌──────────┴───────────┐  │
│  │    Poller     │  │  TxBuilder   │  │        Gas           │  │
│  │(deposit watch)│  │ (build+sign  │  │  (estimation, gwei   │  │
│  │               │  │  RLP encode) │  │   conversion)        │  │
│  └───────────────┘  └──────────────┘  └──────────────────────┘  │
│                                                                 │
│  Stateless — the consuming app manages persistence and          │
│  lifecycle. Poller is the only stateful component (GenServer).  │
└─────────────────────────────────────────────────────────────────┘
```

## Modules

| Module | Purpose |
|--------|---------|
| `Meth.Client` | Ethereum JSON-RPC client — `rpc/3`, `get_balance/2`, `block_number/1`, `gas_price/1`, `eth_call/2`, `get_logs/2`, `send_raw_transaction/2`, `estimate_gas/2`, `get_transaction_count/2`, `get_transaction_receipt/2` |
| `Meth.ERC20` | ERC-20 encoding/decoding — `encode_balance_of/1`, `encode_transfer/2`, `parse_transfer_logs/1`, `transfer_filter/4`, `balance_of/3` |
| `Meth.ERC20.USDT` | USDt-specific — `contract_address/0`, `decimals/0`, `format/1`, `to_raw/1`, `balance_of/2`, `frozen?/2`, `deposit_filter/3` |
| `Meth.Gas` | Gas utilities — `erc20_transfer_gas/0`, `estimate_transfer_fee/1`, `wei_to_gwei/1`, `gwei_to_wei/1` |
| `Meth.Poller` | GenServer deposit watcher — `start_link/1`, `watch_address/2`, `unwatch_address/2` |
| `Meth.TxBuilder` | Build and sign ERC-20 transfer transactions — `build_erc20_transfer/1`, `sign_transaction/2` |

## Usage

### JSON-RPC Client

```elixir
alias Meth.Client

# Get ETH balance (returns wei as integer)
{:ok, balance_wei} = Client.get_balance(rpc_url, "0xaddr...")

# Get current block number
{:ok, block} = Client.block_number(rpc_url)

# Get current gas price
{:ok, gas_price} = Client.gas_price(rpc_url)

# Get transaction nonce
{:ok, nonce} = Client.get_transaction_count(rpc_url, "0xaddr...")

# Read-only contract call
{:ok, result} = Client.eth_call(rpc_url, %{"to" => contract, "data" => calldata})

# Send signed transaction
{:ok, tx_hash} = Client.send_raw_transaction(rpc_url, signed_hex)

# Raw JSON-RPC
{:ok, result} = Client.rpc(rpc_url, "eth_chainId")
```

### ERC-20 Operations

```elixir
alias Meth.ERC20

# Encode a balanceOf call
calldata = ERC20.encode_balance_of("0xaddr...")
# => "0x70a08231000000000000000000000000addr..."

# Encode a transfer call
calldata = ERC20.encode_transfer("0xrecipient...", 1_000_000)
# => "0xa9059cbb000000000000000000000000recipient...amount..."

# Query token balance
{:ok, balance} = ERC20.balance_of(rpc_url, contract, "0xaddr...")

# Parse Transfer event logs
transfers = ERC20.parse_transfer_logs(logs)
# => [%{from: "0x...", to: "0x...", amount: 1000000, tx_hash: "0x...", ...}]

# Build filter for deposits to specific addresses
filter = ERC20.transfer_filter(contract, ["0xaddr1", "0xaddr2"], from_block, to_block)
```

### USDt

```elixir
alias Meth.ERC20.USDT

# Contract info
USDT.contract_address()  # => "0xdAC17F958D2ee523a2206206994597C13D831ec7"
USDT.decimals()          # => 6

# Format raw amount for display
USDT.format(1_500_000)   # => "1.50"
USDT.format(100_000_000) # => "100.00"

# Parse dollar string to raw
USDT.to_raw("1.50")      # => 1_500_000
USDT.to_raw("0.01")      # => 10_000

# Query balance
{:ok, raw_balance} = USDT.balance_of(rpc_url, "0xaddr...")

# Check if address is frozen by Tether
{:ok, frozen?} = USDT.frozen?(rpc_url, "0xaddr...")

# Build deposit filter
filter = USDT.deposit_filter(["0xaddr1", "0xaddr2"], from_block, to_block)
```

### Gas Estimation

```elixir
alias Meth.Gas

Gas.erc20_transfer_gas()           # => 65_000
{:ok, fee} = Gas.estimate_transfer_fee(rpc_url)

# Unit conversions
Gas.wei_to_gwei(20_000_000_000)    # => 20.0
Gas.gwei_to_wei(20)                # => 20_000_000_000
```

### Transaction Building

```elixir
alias Meth.TxBuilder

# Build an ERC-20 transfer (queries nonce + gas price from node)
{:ok, tx} = TxBuilder.build_erc20_transfer(%{
  rpc_url: rpc_url,
  from: "0xsender...",
  contract: "0xdAC17F958D2ee523a2206206994597C13D831ec7",
  to: "0xrecipient...",
  amount: 1_500_000
})

# Sign with private key and get raw hex for broadcast
{:ok, signed_hex} = TxBuilder.sign_transaction(tx, private_key_bytes)

# Broadcast
{:ok, tx_hash} = Meth.Client.send_raw_transaction(rpc_url, signed_hex)
```

### Deposit Watching

```elixir
# Start the poller in your supervision tree
{:ok, _pid} = Meth.Poller.start_link(
  rpc_url: "https://eth-mainnet.example.com",
  contract: Meth.ERC20.USDT.contract_address(),
  watched_addresses: ["0xdeposit_addr_1", "0xdeposit_addr_2"],
  on_deposit: fn transfer ->
    # Called after confirmations are met
    IO.puts("Deposit: #{transfer.amount} from #{transfer.from} to #{transfer.to}")
    IO.puts("TX: #{transfer.tx_hash} at block #{transfer.block_number}")
  end,
  confirmations: 12,
  poll_interval_ms: 15_000
)

# Dynamically add/remove watched addresses
Meth.Poller.watch_address("0xnew_deposit_addr")
Meth.Poller.unwatch_address("0xold_deposit_addr")
```

## Events / Callbacks

The Poller invokes the `:on_deposit` callback with a transfer map when a deposit reaches the required confirmations:

| Field | Type | Description |
|-------|------|-------------|
| `from` | `String.t()` | Sender address |
| `to` | `String.t()` | Recipient address (one of the watched addresses) |
| `amount` | `integer()` | Raw token amount (divide by `10^decimals` for display) |
| `tx_hash` | `String.t()` | Transaction hash |
| `block_number` | `integer()` | Block where the transfer was mined |
| `log_index` | `integer()` | Log index within the transaction |

The Poller deduplicates deposits by `tx_hash:log_index` and only fires the callback once per unique transfer event.

## Architecture

Meth is a **stateless library** — all functions take an RPC URL and return results without maintaining connections or state. The single exception is `Meth.Poller`, a GenServer that polls for Transfer events and tracks pending confirmations in memory. The consuming application owns persistence, lifecycle, and supervision. This makes Meth easy to test (swap in a mock client) and trivial to integrate into any product's supervision tree.

RLP encoding for transaction signing is implemented inline in `TxBuilder` — no external dependency needed. The signing flow uses Erlang's `:crypto` module with `secp256k1` directly.

## Development

### Pre-commit Hook

```bash
git config core.hooksPath hooks
```

### Testing

```bash
# Run all tests
mix test

# Unit tests (pure functions, no GenServers)
mix test test/unit/

# Integration tests (Poller GenServer with mock client)
mix test test/integration/

# Code style
mix credo --strict

# Formatting
mix format --check-formatted

# Dialyzer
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
