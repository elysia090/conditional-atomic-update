(* Independent, ordinary Hardcaml transition: no Ecp5 helpers, mapped names,
   native carry equations, or production called here. *)
open Hardcaml
open Signal

let fields =
  [ "pv",1; "pk",13; "pa",64; "v0",1; "v1",1; "k0",13; "k1",13; "k2",13
  ; "x0",64; "x1",64; "nz0",1; "nz1",1; "qualnz",1
  ; "eq1",1; "eq1q",1; "eq2",1; "col0",1; "hasold",1
  ; "saved0",64; "older",64; "latest",64; "answer",1; "result_valid",1 ]
let width=List.fold_left (fun x (_,w)->x+w) 0 fields
let pack values=concat_msb (List.map (fun (n,_) -> List.assoc n values) fields)
let unpack q =
  let hi=ref (width-1) in
  List.map (fun (n,w) -> let lo= !hi-w+1 in let v=select q !hi lo in hi:=lo-1; n,v) fields

type slot = { valid : Signal.t; key : Signal.t; amount : Signal.t }
type memory_port = { rd : Signal.t; wr : Signal.t; rk : Signal.t; wk : Signal.t; data : Signal.t }

let next regs ~(slot : slot) ~raw ~reset =
  let q n=List.assoc n regs in
  let eq a b = q a ==: q b in
  let valid=q "pv" &: ~:reset in
  let active=q "v1" &: ~:reset in
  let old2=q "eq2" &: q "answer" in
  let hot=q "eq1q" &: q "answer" in
  let base=mux2 hot (q "latest") (mux2 (q "hasold") (q "older") raw) in
  let sum=uresize base 65 +: uresize (q "x1") 65 in
  let ram =
    { rd=valid &: ~:(q "answer" &: eq "pk" "k2")
    ; wr=q "answer" &: q "qualnz" &: ~:reset
    ; rk=q "pk"; wk=q "k2"; data=q "latest" }
  in
  let regs' =
    [ "pv",slot.valid &: ~:reset; "pk",slot.key; "pa",slot.amount
    ; "v0",valid; "v1",q "v0" &: ~:reset
    ; "k0",q "pk"; "k1",q "k0"; "k2",q "k1"
    ; "x0",q "pa"; "x1",q "x0"
    ; "nz0",q "pa" <>: zero 64; "nz1",q "nz0"; "qualnz",q "nz1"
    ; "eq1",q "pv" &: q "v0" &: eq "pk" "k0"; "eq1q",q "eq1"
    ; "eq2",q "pv" &: q "v1" &: eq "pk" "k1"
    ; "col0",~:reset &: ~:(ram.rd)
    ; "hasold",~:reset &: (q "col0" |: old2)
    ; "saved0",q "latest"; "older",mux2 old2 (q "latest") (q "saved0")
    ; "latest",select sum 63 0; "answer",active &: ~:(bit sum 64); "result_valid",active ]
  in
  regs',ram

let input_slot () =
  { valid=input "slot_valid" 1; key=input "slot_key" 13; amount=input "slot_amount" 64 }

let ca_transition () =
  let q=unpack (input "q" width) in
  let d,ram=next q ~slot:(input_slot ()) ~raw:(input "raw" 64) ~reset:(input "reset" 1) in
  let q n=List.assoc n q in
  Circuit.create_exn ~name:"ca_transition"
    [ output "d" (pack d)
    ; output "rd" ram.rd; output "wr" ram.wr; output "rk" ram.rk; output "wk" ram.wk
    ; output "wdata" ram.data; output "result_valid" (q "result_valid"); output "result" (q "answer") ]
