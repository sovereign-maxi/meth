defmodule Meth.Poller do
  @moduledoc """
  Watches for ERC-20 deposits to a set of addresses.

  Polls the Ethereum node for Transfer event logs at a configurable
  interval. When a deposit is confirmed (enough block confirmations),
  invokes the callback function.

  ## Options

  - `:rpc_url` — Ethereum JSON-RPC endpoint (required)
  - `:contract` — ERC-20 contract address to watch (required)
  - `:watched_addresses` — list of deposit addresses (required)
  - `:on_deposit` — callback `fn transfer -> :ok end` (required)
  - `:confirmations` — blocks to wait before confirming (default: 12)
  - `:poll_interval_ms` — polling interval (default: 15_000)
  - `:max_pending` — maximum pending deposits tracked (default: 10_000)
  - `:pending_ttl_blocks` — evict pending entries older than this many blocks (default: 1000)
  - `:name` — GenServer name (default: __MODULE__)
  - `:client` — client module for RPC calls (default: `Meth.Client`)
  """

  use GenServer

  require Logger

  @default_confirmations 12
  @default_poll_interval 15_000
  @default_max_pending 10_000
  @default_pending_ttl_blocks 1000

  # --- Public API ---

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc "Add an address to the watch list."
  @spec watch_address(GenServer.server(), String.t()) :: :ok
  def watch_address(server \\ __MODULE__, address) do
    GenServer.cast(server, {:watch, address})
  end

  @doc "Remove an address from the watch list."
  @spec unwatch_address(GenServer.server(), String.t()) :: :ok
  def unwatch_address(server \\ __MODULE__, address) do
    GenServer.cast(server, {:unwatch, address})
  end

  # --- GenServer Callbacks ---

  @impl GenServer
  def init(opts) do
    rpc_url = Keyword.fetch!(opts, :rpc_url)
    contract = Keyword.fetch!(opts, :contract)
    watched = MapSet.new(Keyword.get(opts, :watched_addresses, []))
    on_deposit = Keyword.fetch!(opts, :on_deposit)
    confirmations = Keyword.get(opts, :confirmations, @default_confirmations)
    interval = Keyword.get(opts, :poll_interval_ms, @default_poll_interval)
    client = Keyword.get(opts, :client, default_client())
    max_pending = Keyword.get(opts, :max_pending, @default_max_pending)
    pending_ttl = Keyword.get(opts, :pending_ttl_blocks, @default_pending_ttl_blocks)

    state = %{
      rpc_url: rpc_url,
      contract: contract,
      watched: watched,
      on_deposit: on_deposit,
      confirmations: confirmations,
      interval: interval,
      client: client,
      max_pending: max_pending,
      pending_ttl: pending_ttl,
      last_block: 0,
      pending: %{}
    }

    # Get initial block number
    case client.block_number(rpc_url) do
      {:ok, block} ->
        schedule_poll(interval)
        {:ok, %{state | last_block: block}}

      {:error, reason} ->
        Logger.warning("Poller: failed to get initial block: #{inspect(reason)}")
        schedule_poll(interval)
        {:ok, state}
    end
  end

  @impl GenServer
  def handle_cast({:watch, address}, state) do
    {:noreply, %{state | watched: MapSet.put(state.watched, address)}}
  end

  @impl GenServer
  def handle_cast({:unwatch, address}, state) do
    {:noreply, %{state | watched: MapSet.delete(state.watched, address)}}
  end

  @impl GenServer
  def handle_info(:poll, state) do
    state1 = poll_for_deposits(state)
    state2 = check_confirmations(state1)
    state3 = evict_stale_pending(state2)
    schedule_poll(state3.interval)
    {:noreply, state3}
  end

  # Catch-all for unexpected messages (e.g., Task exit signals).
  def handle_info(_msg, state) do
    {:noreply, state}
  end

  # --- Private ---

  defp poll_for_deposits(%{watched: watched} = state) when map_size(watched) == 0 do
    state
  end

  defp poll_for_deposits(state) do
    case state.client.block_number(state.rpc_url) do
      {:ok, current_block} when is_integer(current_block) and current_block > state.last_block ->
        do_poll_range(state, current_block)

      {:ok, _same_or_lower} ->
        state

      {:error, reason} ->
        Logger.warning("Poller: block_number failed: #{inspect(reason)}")
        state
    end
  end

  defp do_poll_range(state, current_block) do
    addresses = MapSet.to_list(state.watched)

    # Cap the scan range to avoid huge log requests after downtime.
    from_block = max(state.last_block + 1, current_block - 10_000)

    case Meth.ERC20.transfer_filter(state.contract, addresses, from_block, current_block) do
      {:error, _reason} ->
        # Don't advance last_block on failure — retry the range next poll.
        state

      filter ->
        case state.client.get_logs(state.rpc_url, filter) do
          {:ok, logs} when is_list(logs) ->
            transfers = Meth.ERC20.parse_transfer_logs(logs)
            pending = record_transfers(transfers, state.pending, current_block, state.max_pending)
            %{state | last_block: current_block, pending: pending}

          {:error, reason} ->
            Logger.warning("Poller: get_logs failed: #{inspect(reason)}")
            # Don't advance last_block on failure — retry the range next poll.
            state
        end
    end
  end

  defp record_transfers(transfers, pending, current_block, max_pending) do
    Enum.reduce(transfers, pending, fn transfer, acc ->
      # Enforce max pending limit
      if map_size(acc) >= max_pending do
        Logger.warning("Poller: max_pending (#{max_pending}) reached, dropping deposit")
        acc
      else
        key = "#{transfer.tx_hash}:#{transfer.log_index}"

        if Map.has_key?(acc, key) do
          acc
        else
          Logger.debug("Poller: deposit detected (tx: #{transfer.tx_hash})")

          Map.put(acc, key, %{
            transfer: transfer,
            detected_at: current_block,
            confirmed: false
          })
        end
      end
    end)
  end

  defp check_confirmations(state) do
    case state.client.block_number(state.rpc_url) do
      {:ok, current_block} when is_integer(current_block) ->
        {confirmed, _still_pending} =
          Enum.split_with(state.pending, fn {_key, entry} ->
            # block_number 0 means the log was missing its fields at
            # parse time — it must never confirm. (The parser now
            # drops such logs; this is the belt-and-braces guard.)
            !entry.confirmed and entry.transfer.block_number > 0 and
              current_block - entry.transfer.block_number >= state.confirmations
          end)

        Enum.each(confirmed, fn {_key, entry} ->
          invoke_callback(state.on_deposit, entry.transfer)
        end)

        confirmed_keys = Enum.map(confirmed, fn {key, _entry} -> key end)
        pending = Map.drop(state.pending, confirmed_keys)
        %{state | pending: pending}

      {:error, _reason} ->
        state
    end
  end

  # Evict pending entries that are older than pending_ttl blocks.
  # Prevents unbounded memory growth if confirmations never arrive.
  # Skips eviction if last_block is 0 (not yet synced).
  defp evict_stale_pending(%{last_block: 0} = state), do: state

  defp evict_stale_pending(state) do
    current = state.last_block

    stale_keys =
      state.pending
      |> Enum.filter(fn {_key, entry} ->
        current > entry.detected_at and current - entry.detected_at > state.pending_ttl
      end)
      |> Enum.map(fn {key, _entry} -> key end)

    if stale_keys != [] do
      Logger.warning("Poller: evicting #{length(stale_keys)} stale pending deposits")
    end

    %{state | pending: Map.drop(state.pending, stale_keys)}
  end

  # Run callback in an unlinked spawned process to avoid blocking
  # the poller. Crashes in the callback are isolated.
  defp invoke_callback(callback, transfer) do
    Task.start(fn ->
      try do
        callback.(transfer)
      catch
        kind, reason ->
          Logger.error("Poller: on_deposit callback failed (#{kind}): #{inspect(reason)}")
      end
    end)
  end

  defp schedule_poll(interval) do
    Process.send_after(self(), :poll, interval)
  end

  defp default_client do
    Application.get_env(:meth, :client, Meth.Client)
  end
end
