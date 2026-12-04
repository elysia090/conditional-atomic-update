open Hardcaml
open Signal

let ordinary ({clock; amount; raw; older; latest; have_older; hot; active} : Design.slot) =
  let selected=mux2 hot latest (mux2 have_older older raw) in
  (* One ordinary unsigned subtraction, including its borrow bit. RAM
     encoding is held constant across all arms, so invert at the boundary. *)
  let difference=uresize (~:selected) 65 -: uresize amount 65 in
  let capture=reg (Reg_spec.create () ~clock) in
  let state=capture (~:(select difference 63 0)) in
  let answer=capture (active &: ~:(bit difference 64)) in
  answer,state

let fused ({clock; amount; raw; older; latest; have_older; hot; active} : Design.slot) =
  let backing=mux2 have_older older raw in
  (* Use the same native arithmetic as the proposal. Resolve the last
     newest-state select in the carry stage itself, not an extra LUT. *)
  let data,carry=Ecp5.sum "selected" ~amount ~raw:backing ~saved:latest ~sel:hot in
  let capture=reg (Reg_spec.create () ~clock) in
  let state=Ecp5.named "selected_state_q" (capture data) in
  let answer=Ecp5.named "selected_answer_q" (capture (Ecp5.accept "selected_accept" ~active carry)) in
  answer,state

let () =
  if Array.length Sys.argv <> 3 then invalid_arg "emit_control.exe ordinary|fused BALANCES";
  let update=match Sys.argv.(1) with
    | "ordinary"->ordinary | "fused"->fused | _->invalid_arg "unknown control" in
  Rtl.print Verilog (Design.circuit ~update (Image.read Sys.argv.(2)))
