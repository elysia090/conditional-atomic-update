open Hardcaml

let () =
  let open Signal in
  let width = 64 in
  let raw = input "raw" width in
  let older = input "older" width in
  let prior = input "prior" width in
  let amount = input "amount" width in
  let have = input "have" 1 in
  let hot = input "hot" 1 in
  let state = mux2 hot prior (mux2 have older raw) in
  let sum = uresize state (width + 1) +: uresize amount (width + 1) in
  let circuit = Circuit.create_exn ~name:"forwarded_sum" [ output "sum" sum ] in
  Rtl.print Verilog circuit
