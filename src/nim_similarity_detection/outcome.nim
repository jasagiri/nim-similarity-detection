## What a command line run prints and exits with (ADR-SIM-0001 CLI-*, ADR-SIM-0002 NEAR-13).

type CliOutcome* = object
  code*: int
  stdout*: string
  stderr*: string
