defmodule Meth.PollerTest do
  use ExUnit.Case, async: false

  alias Meth.MockClient
  alias Meth.Poller

  @transfer_topic "0xddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"

  setup do
    MockClient.ensure_table()
    MockClient.clear_responses()
    :ok
  end

  defp start_poller(opts) do
    defaults = [
      rpc_url: "http://mock:8545",
      contract: "0xdAC17F958D2ee523a2206206994597C13D831ec7",
      watched_addresses: [],
      on_deposit: fn _transfer -> :ok end,
      poll_interval_ms: 60_000,
      client: MockClient
    ]

    Poller.start_link(Keyword.merge(defaults, opts))
  end

  describe "start_link/1" do
    test "starts the poller GenServer" do
      MockClient.set_response(:block_number, {:ok, 100})

      {:ok, pid} = start_poller(name: :test_poller_start)

      assert Process.alive?(pid)
      GenServer.stop(pid)
    end

    test "starts with custom name" do
      MockClient.set_response(:block_number, {:ok, 100})

      {:ok, pid} = start_poller(name: :test_poller_custom_name)

      assert Process.alive?(pid)
      assert Process.whereis(:test_poller_custom_name) == pid
      GenServer.stop(pid)
    end

    test "handles block_number failure on init gracefully" do
      MockClient.set_response(:block_number, {:error, :timeout})

      {:ok, pid} = start_poller(name: :test_poller_init_fail)

      assert Process.alive?(pid)
      state = :sys.get_state(pid)
      assert state.last_block == 0
      GenServer.stop(pid)
    end
  end

  describe "watch_address/2" do
    test "adds address to watch list" do
      MockClient.set_response(:block_number, {:ok, 100})

      {:ok, pid} = start_poller(name: :test_poller_watch)

      assert Poller.watch_address(:test_poller_watch, "0xnewaddr") == :ok

      # Give the cast time to process
      :timer.sleep(10)

      state = :sys.get_state(pid)
      assert MapSet.member?(state.watched, "0xnewaddr")
      GenServer.stop(pid)
    end
  end

  describe "unwatch_address/2" do
    test "removes address from watch list" do
      MockClient.set_response(:block_number, {:ok, 100})

      {:ok, pid} =
        start_poller(
          name: :test_poller_unwatch,
          watched_addresses: ["0xwatched"]
        )

      # Verify address is watched
      :timer.sleep(10)
      state = :sys.get_state(pid)
      assert MapSet.member?(state.watched, "0xwatched")

      # Unwatch it
      Poller.unwatch_address(:test_poller_unwatch, "0xwatched")
      :timer.sleep(10)

      updated_state = :sys.get_state(pid)
      refute MapSet.member?(updated_state.watched, "0xwatched")
      GenServer.stop(pid)
    end
  end

  describe "polling" do
    test "sends :poll message on schedule" do
      MockClient.set_response(:block_number, {:ok, 100})

      {:ok, pid} =
        start_poller(
          name: :test_poller_poll,
          poll_interval_ms: 50
        )

      # Wait for at least one poll cycle
      :timer.sleep(100)

      # Process should still be alive after polling
      assert Process.alive?(pid)
      GenServer.stop(pid)
    end

    test "handles block_number error gracefully during poll" do
      MockClient.set_response(:block_number, {:ok, 100})

      {:ok, pid} =
        start_poller(
          name: :test_poller_error,
          watched_addresses: ["0xaddr"],
          poll_interval_ms: 50
        )

      # Switch to error response
      MockClient.set_response(:block_number, {:error, :timeout})

      # Wait for poll cycle — should not crash
      :timer.sleep(100)
      assert Process.alive?(pid)
      GenServer.stop(pid)
    end
  end

  describe "deposit detection" do
    test "detects deposit and invokes callback after confirmations" do
      test_pid = self()

      # Initial block
      MockClient.set_response(:block_number, {:ok, 100})

      from_padded =
        "0x" <> String.duplicate("0", 24) <> "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

      to_padded = "0x" <> String.duplicate("0", 24) <> "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

      # Set up transfer logs to be returned
      transfer_logs = [
        %{
          "topics" => [@transfer_topic, from_padded, to_padded],
          "data" => "0x" <> String.duplicate("0", 58) <> "0f4240",
          "transactionHash" => "0xtxhash_deposit",
          "blockNumber" => "0x65",
          "logIndex" => "0x0"
        }
      ]

      MockClient.set_response(:get_logs, {:ok, transfer_logs})

      {:ok, pid} =
        start_poller(
          name: :test_poller_deposit,
          watched_addresses: ["0xbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"],
          on_deposit: fn transfer -> send(test_pid, {:deposit, transfer}) end,
          confirmations: 2,
          poll_interval_ms: 50
        )

      # Advance block number to trigger detection
      MockClient.set_response(:block_number, {:ok, 101})
      :timer.sleep(100)

      # Advance past confirmations threshold (detected at block 101,
      # transfer at block 101 (0x65), needs 2 confirmations, so block 103+)
      MockClient.set_response(:block_number, {:ok, 105})
      :timer.sleep(200)

      # Should have received the deposit callback
      assert_receive {:deposit, transfer}, 1_000
      assert transfer.amount == 1_000_000
      assert transfer.tx_hash == "0xtxhash_deposit"

      GenServer.stop(pid)
    end

    test "does not fire callback before enough confirmations" do
      test_pid = self()

      MockClient.set_response(:block_number, {:ok, 100})

      from_padded =
        "0x" <> String.duplicate("0", 24) <> "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

      to_padded = "0x" <> String.duplicate("0", 24) <> "cccccccccccccccccccccccccccccccccccccccc"

      transfer_logs = [
        %{
          "topics" => [@transfer_topic, from_padded, to_padded],
          "data" => "0x" <> String.duplicate("0", 62) <> "01",
          "transactionHash" => "0xtx_early",
          "blockNumber" => "0x64",
          "logIndex" => "0x0"
        }
      ]

      MockClient.set_response(:get_logs, {:ok, transfer_logs})

      {:ok, pid} =
        start_poller(
          name: :test_poller_no_early,
          watched_addresses: ["0xcccccccccccccccccccccccccccccccccccccccc"],
          on_deposit: fn transfer -> send(test_pid, {:deposit, transfer}) end,
          confirmations: 100,
          poll_interval_ms: 50
        )

      # Advance just one block — not enough confirmations
      MockClient.set_response(:block_number, {:ok, 102})
      :timer.sleep(150)

      refute_receive {:deposit, _}, 100

      GenServer.stop(pid)
    end
  end
end
