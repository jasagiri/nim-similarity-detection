import std/tables

type Registry = object
  names: Table[string, int]

proc register(r: var Registry; name: string): int =
  if name in r.names:
    return r.names[name]
  result = r.names.len
  r.names[name] = result
