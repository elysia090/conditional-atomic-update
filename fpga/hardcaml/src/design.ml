open Hardcaml
open Signal
open Ecp5

type slot =
  { clock : Signal.t; amount : Signal.t; raw : Signal.t; older : Signal.t
  ; latest : Signal.t; have_older : Signal.t; hot : Signal.t; active : Signal.t }

let evaluate { clock; amount; raw; older; latest; have_older; hot; active } =
  let cold_data,cold_carry=sum "cold" ~amount ~raw ~saved:older ~sel:have_older in
  let hot_data,hot_carry=sum "hot" ~amount ~raw:latest ~saved:(zero dataw) ~sel:gnd in
  let cold_ok=accept "cold_accept" ~active cold_carry in
  let hot_ok=accept "hot_accept" ~active hot_carry in
  let next_answer=preload clock "answer_q" hot cold_ok hot_ok in
  let next_latest=concat_lsb (List.init dataw (fun j ->
    preload clock (fmt "state_q_%d" j) hot (bit cold_data j) (bit hot_data j))) in
  next_answer,next_latest

let circuit ~update balances =
  let clock=input "clk" 1 in
  let reset=input "reset" 1 in
  let iv=input "slot_valid" 1 in
  let ik=input "slot_key" keyw in
  let ix=input "slot_amount" dataw in
  let spec=Reg_spec.create () ~clock in
  let clear=Reg_spec.create () ~clock ~clear:reset in
  let r n data=named n (reg spec data) in
  let rc n data=named n (reg clear data) in
  (* Same timed producer boundary as the published measurements. *)
  let req=rc "pv" iv and key=r "pk" ik and amount=r "pa" ix in
  let latest=named "latest" (wire dataw) and answer=named "answer" (wire 1) in
  let v0=rc "v0" req in
  let v1=rc "v1" v0 in
  let k0=r "k0" key in
  let k1=r "k1" k0 in
  let k2=r "k2" k1 in
  let x0=r "x0" amount in
  let x1=r "x1" x0 in
  let nz0=r "nz0" (reduce ~f:( |: ) (bits_lsb amount)) in
  let nz1=r "nz1" nz0 in
  let nz2=r "qualnz" nz1 in
  let eq1=r "eq1" (age_match "eq1" ~key ~old:k0 ~current_valid:req ~previous_valid:v0) in
  let eq1q=r "eq1q" eq1 in
  let eq2=r "eq2" (age_match "eq2" ~key ~old:k1 ~current_valid:req ~previous_valid:v1) in
  let rd=named "rd" (read_enable ~key ~writer:k2 ~accepted:answer ~req ~reset) in
  let wr=named "wr" (~:reset &: (answer &: nz2)) in
  let col0=rc "col0" (~:rd) in
  let base=read_ram ~clock ~read:rd ~write:wr ~key ~writer:k2 ~update:latest balances in
  let raw=named "raw" base in
  let saved0=r "saved0" latest in
  let old2=eq2 &: answer in
  let older=r "older" (mux2 old2 latest saved0) in
  let hasold=rc "hasold" (col0 |: old2) in
  let hot=named "hot" (eq1q &: answer) in
  let active=named "active" (v1 &: ~:reset) in
  let next_answer,next_latest =
    update { clock; amount=x1; raw; older; latest; have_older=hasold; hot; active } in
  answer <== next_answer;
  latest <== next_latest;
  Circuit.create_exn ~name:"ca_stripe_ingress"
    [output "result_valid" (r "rv" active); output "result" answer]

let production = circuit ~update:evaluate
