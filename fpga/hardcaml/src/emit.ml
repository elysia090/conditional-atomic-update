let () =
  if Array.length Sys.argv <> 2 then invalid_arg "emit.exe CANONICAL_BALANCE_IMAGE";
  Ecp5.check_carry ();
  Hardcaml.Rtl.print Verilog (Design.production (Image.read Sys.argv.(1)))
