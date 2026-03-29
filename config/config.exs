import Config

config :meth,
  chain_id: 1,
  finch_name: Meth.Finch

config :logger,
  level: :info

import_config "#{config_env()}.exs"
