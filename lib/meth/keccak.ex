defmodule Meth.Keccak do
  @moduledoc """
  Pure-Elixir Keccak-256 (the Ethereum digest — NOT the finalized
  SHA3-256, which uses different padding).

  Erlang's `:crypto` does not guarantee a keccak digest on every
  build (OpenSSL provides SHA3, not Keccak), and Ethereum signing is
  defined over Keccak-256. This implementation keeps transaction
  hashing available on any runtime. It is slow relative to a NIF and
  must only be used for the short, fixed-size inputs Meth hashes
  (transaction payloads, selector strings).

  Verified against published Keccak-256 test vectors in
  `test/unit/meth/keccak_test.exs`.
  """

  import Bitwise

  @mask64 0xFFFFFFFFFFFFFFFF

  # Round constants for the 24 rounds of the Keccak-f[1600] permutation.
  @round_constants [
    0x0000000000000001,
    0x0000000000008082,
    0x800000000000808A,
    0x8000000080008000,
    0x000000000000808B,
    0x0000000080000001,
    0x8000000080008081,
    0x8000000000008009,
    0x000000000000008A,
    0x0000000000000088,
    0x0000000080008009,
    0x000000008000000A,
    0x000000008000808B,
    0x800000000000008B,
    0x8000000000008089,
    0x8000000000008003,
    0x8000000000008002,
    0x8000000000000080,
    0x000000000000800A,
    0x800000008000000A,
    0x8000000080008081,
    0x8000000000008080,
    0x0000000080000001,
    0x8000000080008008
  ]

  # Rotation offsets r[x][y], x-major: flat index x * 5 + y.
  @rotation_offsets [
    0,
    36,
    3,
    41,
    18,
    1,
    44,
    10,
    45,
    2,
    62,
    6,
    43,
    15,
    61,
    28,
    55,
    25,
    21,
    56,
    27,
    20,
    39,
    8,
    14
  ]

  @rate_bytes 136

  @doc """
  Computes the Keccak-256 digest of `data`, returned as a 32-byte binary.
  """
  @spec hash_256(binary()) :: binary()
  def hash_256(data) when is_binary(data) do
    data
    |> pad()
    |> absorb()
    |> squeeze32()
  end

  @doc """
  Computes the Keccak-256 digest of `data`, returned as lowercase hex.
  """
  @spec hex_256(binary()) :: String.t()
  def hex_256(data) when is_binary(data) do
    Base.encode16(hash_256(data), case: :lower)
  end

  # --- Sponge Construction ---

  # Keccak pad10*1 with the 0x01 domain byte (0x06 would be SHA3).
  defp pad(data) do
    pad_len = @rate_bytes - rem(byte_size(data), @rate_bytes)

    if pad_len == 1 do
      data <> <<0x81>>
    else
      data <> <<0x01>> <> :binary.copy(<<0>>, pad_len - 2) <> <<0x80>>
    end
  end

  defp absorb(padded) do
    blocks = div(byte_size(padded), @rate_bytes)

    Enum.reduce(0..(blocks - 1), empty_state(), fn block_index, state ->
      block = binary_part(padded, block_index * @rate_bytes, @rate_bytes)

      state
      |> xor_block(block)
      |> permute()
    end)
  end

  defp empty_state, do: Tuple.duplicate(0, 25)

  # XOR a 136-byte block into the first 17 lanes, little-endian.
  defp xor_block(state, block) do
    Enum.reduce(0..16, state, fn lane, acc ->
      lane_value = :binary.decode_unsigned(binary_part(block, lane * 8, 8), :little)
      put_elem(acc, lane, bxor64(elem(acc, lane), lane_value))
    end)
  end

  # Only 32 bytes are needed for a 256-bit digest — one squeeze block.
  defp squeeze32(state) do
    for lane <- 0..3, into: <<>> do
      <<elem(state, lane)::little-64>>
    end
  end

  # --- Keccak-f[1600] Permutation ---

  defp permute(state) do
    Enum.reduce(@round_constants, state, fn rc, acc -> round(acc, rc) end)
  end

  defp round(state, rc) do
    state
    |> theta()
    |> rho_pi()
    |> chi()
    |> iota(rc)
  end

  # θ: mix column parities into neighbouring columns.
  defp theta(state) do
    c = fn x ->
      Enum.reduce(0..4, 0, fn y, acc -> bxor64(acc, elem(state, x + y * 5)) end)
    end

    columns = for x <- 0..4, do: c.(x)

    d = fn x ->
      bxor64(
        Enum.at(columns, rem(x + 4, 5)),
        rotl64(Enum.at(columns, rem(x + 1, 5)), 1)
      )
    end

    Enum.reduce(0..24, state, fn i, acc ->
      put_elem(acc, i, bxor64(elem(acc, i), d.(rem(i, 5))))
    end)
  end

  # ρ then π: rotate each lane, then transpose it to its new position.
  # new[x][y] = rot(old[(x + 3y) mod 5][x], r[(x + 3y) mod 5][x]).
  defp rho_pi(state) do
    Enum.reduce(0..24, empty_state(), fn i, acc ->
      x = rem(i, 5)
      y = div(i, 5)
      source_x = rem(x + 3 * y, 5)
      source = source_x + 5 * x
      offset = Enum.at(@rotation_offsets, source_x * 5 + x)
      put_elem(acc, i, rotl64(elem(state, source), offset))
    end)
  end

  # χ: the non-linear step, row-wise.
  defp chi(state) do
    Enum.reduce(0..24, state, fn i, acc ->
      x = rem(i, 5)
      y = div(i, 5)
      a = elem(state, i)
      b = elem(state, rem(x + 1, 5) + 5 * y)
      c = elem(state, rem(x + 2, 5) + 5 * y)
      put_elem(acc, i, bxor64(a, band64(band(bnot64(b), c))))
    end)
  end

  # ι: inject the round constant.
  defp iota(state, rc), do: put_elem(state, 0, bxor64(elem(state, 0), rc))

  # --- 64-bit Helpers ---

  defp rotl64(value, 0), do: band64(value)

  defp rotl64(value, shift) do
    band(value <<< shift ||| value >>> (64 - shift), @mask64)
  end

  defp band64(value), do: band(value, @mask64)
  defp bxor64(a, b), do: band(bxor(a, b), @mask64)
  defp bnot64(a), do: band(bnot(a), @mask64)
end
