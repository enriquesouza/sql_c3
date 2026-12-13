import SqlSpec
def main : IO Unit := do
  for (name, text) in SqlSpec.allGenerated do
    IO.FS.writeFile ("../test/" ++ name) text
