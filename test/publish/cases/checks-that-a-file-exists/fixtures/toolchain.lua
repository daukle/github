-- The toolchain a [publish.*] block's "from" names, with the task that leaves
-- the file to publish: its digest is taken before gh runs, so it has to exist.
daukle.plugin{ api = 1, uses = { "write" } }

daukle.toolchain{
  name = "fixture",
  generate = function() return {} end,
}

daukle.task{
  name = "fixture:jar",
  run = function() daukle.write{ path = "greeter.jar", text = "a jar\n" } end,
}
