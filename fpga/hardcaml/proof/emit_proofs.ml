open Hardcaml

let () =
  let proofs=Watched_row.evaluator () in
  Rtl.print Verilog (Contract.ca_transition ());
  Rtl.print Verilog proofs;
  let fields=open_out (Filename.concat Sys.argv.(1) "roles.tsv") in
  List.iter (fun (n,w)->Printf.fprintf fields "%s\t%d\n" n w) Contract.fields;
  close_out fields;
  let outputs=open_out (Filename.concat Sys.argv.(1) "assertions.txt") in
  List.iter (fun signal->
    match Signal.names signal with [n]->output_string outputs (n^"\n") | _->assert false)
    (Circuit.outputs proofs);
  close_out outputs
