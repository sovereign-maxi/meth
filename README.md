# Meth

Because doing Ethereum is just as bad as doing meth.

Stateless Ethereum primitives: JSON-RPC client, ERC-20 token operations, deposit watching, gas estimation, and transaction building with EIP-155/EIP-2 signing. Products depend on Meth for all Ethereum chain interactions.

Source: [github.com/sovereign-maxi/meth](https://github.com/sovereign-maxi/meth)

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
│  │               │  │  RLP+EIP155) │  │   conversion)        │  │
│  └───────────────┘  └──────┬───────┘  └──────────────────────┘  │
│                            │                                    │
│                     ┌──────┴───────┐                            │
│                     │  Secp256k1   │                            │
│                     │ (EC recover, │                            │
│                     │  v-value)    │                            │
│                     └──────────────┘                            │
│                                                                 │
│  Stateless — the consuming app manages persistence and          │
│  lifecycle. Poller is the only stateful component (GenServer).  │
└─────────────────────────────────────────────────────────────────┘
```

## Modules

| Module | Purpose |
|--------|---------|
| `Meth.Client` | Ethereum JSON-RPC client — `rpc/4`, `get_balance/2`, `block_number/1`, `gas_price/1`, `eth_call/2`, `get_logs/2`, `send_raw_transaction/2`, `estimate_gas/2`, `get_transaction_count/3`, `get_transaction_receipt/2` |
| `Meth.ERC20` | ERC-20 encoding/decoding — `encode_balance_of/1`, `encode_transfer/2`, `parse_transfer_logs/1`, `transfer_filter/4`, `balance_of/3` |
| `Meth.ERC20.USDT` | USDt-specific — `contract_address/0`, `decimals/0`, `format/1`, `to_raw/1`, `balance_of/2`, `frozen?/2`, `deposit_filter/3` |
| `Meth.Gas` | Gas utilities — `erc20_transfer_gas/0`, `estimate_transfer_fee/1`, `wei_to_gwei/1`, `gwei_to_wei/1` |
| `Meth.Poller` | GenServer deposit watcher — `start_link/1`, `watch_address/2`, `unwatch_address/2` |
| `Meth.TxBuilder` | Build and sign ERC-20 transfers — `build_erc20_transfer/1`, `sign_transaction/3` |
| `Meth.Secp256k1` | EC point recovery for ECDSA v-value derivation — `recovery_id/4`, `derive_pubkey/1` |
| `Meth.Keccak` | Pure-Elixir Keccak-256 (Ethereum digest — not SHA3-256) for runtimes where OpenSSL doesn't ship keccak |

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

# Get transaction nonce (use "pending" to account for mempool)
{:ok, nonce} = Client.get_transaction_count(rpc_url, "0xaddr...", "pending")

# Read-only contract call
{:ok, result} = Client.eth_call(rpc_url, %{"to" => contract, "data" => calldata})

# Send signed transaction
{:ok, tx_hash} = Client.send_raw_transaction(rpc_url, signed_hex)

# Raw JSON-RPC (with custom timeout)
{:ok, result} = Client.rpc(rpc_url, "eth_chainId", [], timeout_ms: 5_000)
```

### ERC-20 Operations

```elixir
alias Meth.ERC20

# Encode a balanceOf call
{:ok, calldata} = ERC20.encode_balance_of("0xaddr...")

# Encode a transfer call
{:ok, calldata} = ERC20.encode_transfer("0xrecipient...", 1_000_000)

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

# Format raw amount for display (full 6-decimal precision)
USDT.format(1_500_000)   # => "1.500000"
USDT.format(1_234_567)   # => "1.234567"

# Parse dollar string to raw (integer arithmetic, no float precision loss)
{:ok, 1_500_000} = USDT.to_raw("1.50")
{:ok, 290_000}   = USDT.to_raw("0.29")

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

# Build an ERC-20 transfer (queries nonce with "pending" + gas price)
{:ok, tx} = TxBuilder.build_erc20_transfer(%{
  rpc_url: rpc_url,
  from: "0xsender...",
  contract: "0xdAC17F958D2ee523a2206206994597C13D831ec7",
  to: "0xrecipient...",
  amount: 1_500_000
})

# Sign with 32-byte private key (EIP-155 + EIP-2 compliant).
# chain_id is a required argument — signing for the wrong chain
# must never happen silently.
{:ok, signed_hex} = TxBuilder.sign_transaction(tx, private_key_bytes, 1)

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
    # Called asynchronously after confirmations are met
    MyApp.handle_deposit(transfer)
  end,
  confirmations: 12,
  poll_interval_ms: 15_000,
  max_pending: 10_000,
  pending_ttl_blocks: 1000
)

# Dynamically add/remove watched addresses
Meth.Poller.watch_address("0xnew_deposit_addr")
Meth.Poller.unwatch_address("0xold_deposit_addr")
```

## Events / Callbacks

The Poller invokes the `:on_deposit` callback with a transfer map when a deposit reaches the required confirmations. Callbacks run in a spawned process to avoid blocking the poller.

| Field | Type | Description |
|-------|------|-------------|
| `from` | `String.t()` | Sender address |
| `to` | `String.t()` | Recipient address (one of the watched addresses) |
| `amount` | `integer()` | Raw token amount (divide by `10^decimals` for display) |
| `tx_hash` | `String.t()` | Transaction hash |
| `block_number` | `integer()` | Block where the transfer was mined |
| `log_index` | `integer()` | Log index within the transaction |

The Poller deduplicates deposits by `tx_hash:log_index` and only fires the callback once per unique transfer event. Pending deposits are evicted after `pending_ttl_blocks` to prevent unbounded memory growth.

## Architecture

Meth is a **stateless library** — all functions take an RPC URL and return results without maintaining connections or state. The single exception is `Meth.Poller`, a GenServer that polls for Transfer events and tracks pending confirmations in memory. The consuming application owns persistence, lifecycle, and supervision.

**Signing** uses Erlang's `:crypto` module for secp256k1 ECDSA, with a pure-Elixir EC point recovery implementation (`Meth.Secp256k1`) to derive the correct EIP-155 v-value. Signatures are EIP-2 normalized (low-s). RLP encoding is implemented inline — no external dependency.

**Error handling** follows `{:ok, result} | {:error, reason}` throughout. Functions that accept addresses validate hex encoding. The Client handles null RPC results, malformed hex, and HTTP errors. Parse functions skip malformed inputs rather than crashing.

## Configuration

```elixir
# config/config.exs
config :meth,
  finch_name: Meth.Finch   # Finch pool name (must be started by your app)
```

The chain id is a required argument to `TxBuilder.sign_transaction/3`
(EIP-155 binds the signature to it), and the USDt contract address is a
constant (`Meth.ERC20.USDT.contract_address/0`); neither is read from
application env.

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
    {:finch, "~> 0.19"}
  ]
end
```

## License

MIT. See [LICENSE](LICENSE).
