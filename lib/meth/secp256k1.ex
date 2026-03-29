defmodule Meth.Secp256k1 do
  @moduledoc """
  Minimal secp256k1 elliptic curve operations for ECDSA recovery.

  Used exclusively to determine the correct recovery id (v value)
  for EIP-155 transaction signatures. Signing itself is done by
  Erlang's `:crypto` module (OpenSSL).
  """

  # secp256k1 curve parameters
  @p 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F
  @n 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
  @gx 0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798
  @gy 0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8

  @doc """
  Determine the ECDSA recovery id (0 or 1) for a signature.

  Given the message hash, signature components (r, s as integers),
  and the signer's uncompressed public key (64 bytes, no 04 prefix),
  returns the recovery id that allows ecrecover to produce the
  correct public key.
  """
  @spec recovery_id(binary(), non_neg_integer(), non_neg_integer(), binary()) ::
          0 | 1
  def recovery_id(msg_hash, r_int, s_int, expected_pubkey_64) do
    Enum.find(0..1, 0, fn rid ->
      case ecrecover(msg_hash, r_int, s_int, rid) do
        {:ok, recovered} -> recovered == expected_pubkey_64
        :error -> false
      end
    end)
  end

  @doc """
  Derive the uncompressed public key (64 bytes, no 04 prefix) from a
  32-byte private key.
  """
  @spec derive_pubkey(binary()) :: binary()
  def derive_pubkey(private_key) when byte_size(private_key) == 32 do
    {pubkey, _priv} = :crypto.generate_key(:ecdh, :secp256k1, private_key)
    # Strip the 0x04 uncompressed prefix
    <<4, xy::binary-64>> = pubkey
    xy
  end

  # --- EC Recover ---

  # Recover the public key from a signature and recovery id.
  # Returns {:ok, pubkey_64_bytes} or :error.
  defp ecrecover(msg_hash, r_int, s_int, recovery_id) do
    z = :binary.decode_unsigned(msg_hash)

    # Compute R point: find y from r on the curve
    with {:ok, r_y} <- recover_y(r_int, recovery_id) do
      r_point = {r_int, r_y}

      # Q = r⁻¹ × (s×R - z×G)
      r_inv = mod_inverse(r_int, @n)

      sr = ec_mul(r_point, mod(s_int, @n))
      zg = ec_mul({@gx, @gy}, mod(z, @n))
      neg_zg = {elem(zg, 0), mod(-elem(zg, 1), @p)}
      sum_point = ec_add(sr, neg_zg)
      {qx, qy} = ec_mul(sum_point, r_inv)

      qx_bin = int_to_bin32(qx)
      qy_bin = int_to_bin32(qy)
      {:ok, qx_bin <> qy_bin}
    end
  rescue
    _error in [ArithmeticError, MatchError, RuntimeError] -> :error
  end

  # Compute y-coordinate from x on secp256k1: y² = x³ + 7 (mod p).
  # recovery_id determines which of the two roots to return.
  defp recover_y(x, recovery_id) do
    # y² = x³ + 7 mod p
    y_sq = mod(pow_mod(x, 3, @p) + 7, @p)

    # Square root via p ≡ 3 (mod 4): y = y_sq^((p+1)/4) mod p
    y = pow_mod(y_sq, div(@p + 1, 4), @p)

    # Verify the root is valid
    if mod(y * y - y_sq, @p) != 0 do
      :error
    else
      # Choose y based on recovery_id parity
      chosen = if rem(y, 2) == recovery_id, do: y, else: @p - y
      {:ok, chosen}
    end
  end

  # --- EC Point Arithmetic (affine coordinates) ---

  defp ec_add(:infinity, q), do: q
  defp ec_add(p, :infinity), do: p

  defp ec_add({x1, y1}, {x2, y2}) do
    cond do
      x1 == x2 and mod(y1 + y2, @p) == 0 ->
        :infinity

      x1 == x2 and y1 == y2 ->
        ec_double({x1, y1})

      true ->
        lam = mod((y2 - y1) * mod_inverse(mod(x2 - x1, @p), @p), @p)
        x3 = mod(lam * lam - x1 - x2, @p)
        y3 = mod(lam * (x1 - x3) - y1, @p)
        {x3, y3}
    end
  end

  defp ec_double(:infinity), do: :infinity

  defp ec_double({x, y}) do
    lam = mod(3 * x * x * mod_inverse(mod(2 * y, @p), @p), @p)
    x3 = mod(lam * lam - 2 * x, @p)
    y3 = mod(lam * (x - x3) - y, @p)
    {x3, y3}
  end

  # Double-and-add scalar multiplication.
  # Not constant-time — only used for public recovery, never with secret scalars.
  defp ec_mul(_point, 0), do: :infinity
  defp ec_mul(point, 1), do: point

  defp ec_mul(point, scalar) when scalar > 0 do
    half = ec_mul(ec_double(point), div(scalar, 2))

    if rem(scalar, 2) == 1 do
      ec_add(point, half)
    else
      half
    end
  end

  # --- Modular Arithmetic ---

  defp mod(a, m) do
    r = rem(a, m)
    if r < 0, do: r + m, else: r
  end

  defp mod_inverse(a, m) do
    {g, x, _y} = extended_gcd(mod(a, m), m)
    if g != 1, do: raise("no inverse")
    mod(x, m)
  end

  defp extended_gcd(0, b), do: {b, 0, 1}

  defp extended_gcd(a, b) do
    {g, x, y} = extended_gcd(rem(b, a), a)
    {g, y - div(b, a) * x, x}
  end

  defp pow_mod(base, exp, m) do
    base |> :crypto.mod_pow(exp, m) |> :binary.decode_unsigned()
  end

  defp int_to_bin32(int) do
    bin = :binary.encode_unsigned(int)

    case byte_size(bin) do
      n when n >= 32 -> binary_part(bin, n - 32, 32)
      n -> <<0::size((32 - n) * 8)>> <> bin
    end
  end
end
