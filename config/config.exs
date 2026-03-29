import Config

# chain_id: Ethereum chain ID for EIP-155 transaction signing.
# 1 = mainnet. Override in your app's config for testnets:
#   config :meth, chain_id: 11155111  # Sepolia
#   config :meth, chain_id: 5         # Goerli
config :meth,
  chain_id: 1,
  finch_name: Meth.Finch

config :logger,
  level: :info

import_config "#{config_env()}.exs"
