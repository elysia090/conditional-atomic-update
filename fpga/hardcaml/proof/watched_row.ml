open Hardcaml
open Signal
open Contract

let evaluator () =
  let clock=input "clk" 1 in
  let reset=input "reset" 1 in
  let watch=input "watched" 13 in
  let other=input "other_row" 64 in
  let spec=Reg_spec.create () ~clock in
  let cleared=Reg_spec.create () ~clock ~clear:reset in
  let state=wire Contract.width in
  let raw=wire 64 in
  let reqs=unpack state in
  let q n=List.assoc n reqs in
  let d,ram=next reqs ~slot:(input_slot ()) ~raw ~reset in
  let dget n=List.assoc n d in
  state <== reg spec (pack d);
  let row=wire 64 in
  let own_write=ram.wr &: (ram.wk ==: watch) in
  row <== reg spec ~enable:own_write ram.data;
  let sampled=reg spec ~enable:ram.rd (mux2 (ram.rk ==: watch) row other) in
  raw <== reg spec sampled;

  let balance=wire 64 in
  let accepted=q "pv" &: (q "pk" ==: watch) &: (balance >=: q "pa") in
  let changed=accepted &: (q "pa" <>: zero 64) in
  let next_balance=balance -: q "pa" in
  balance <== reg spec (mux2 reset (~:row) (mux2 accepted next_balance balance));
  let series spec s =
    let e0=reg spec s in
    let e1=reg spec e0 in
    [|e0;e1;reg spec e1|]
  in
  let valid=series cleared (q "pv")
  and accepted=series cleared accepted
  and changed=series cleared changed
  and keys=series spec (q "pk")
  and amount=series spec (q "pa")
  and before=series spec (~:balance)
  and after=series spec (~:next_balance) in
  let hot=q "eq1q" &: q "answer" in
  let cold=mux2 (q "hasold") (q "older") raw in
  let used=mux2 hot (q "latest") cold in
  let base=mux2 (q "col0") (q "saved0") sampled in
  let including_age2=mux2 changed.(2) after.(2) base in
  let including_age1=mux2 changed.(1) after.(1) including_age2 in
  let watch_age i=keys.(i) ==: watch in
  let if_ p v = ~:p |: v in
  let all xs=reduce ~f:( &: ) xs in
  let local name s=output name (if_ (~:reset) s) in
  Circuit.create_exn ~name:"ca_watched"
    [ output "collision_free" (~:(ram.rd &: ram.wr &: (ram.rk ==: ram.wk)))
    ; output "reset_is_quiet"
        (if_ reset (~:(ram.wr |: ram.rd |: dget "answer" |: dget "result_valid" |: dget "pv")))
    ; local "resident_plus_pending"
        (~:balance ==: mux2 changed.(0) after.(0)
            (mux2 changed.(1) after.(1) (mux2 changed.(2) after.(2) row)))
    ; local "exact_write" (own_write ==: changed.(2))
    ; local "exact_completion_valid" (q "result_valid" ==: valid.(2))
    ; local "exact_completion" (if_ ((~:(valid.(2))) |: watch_age 2) (q "answer" ==: accepted.(2)))
    ; local "empty_slot_does_not_write" (if_ (~:(valid.(2))) (~:(ram.wr)))
    ; local "write_metadata" (if_ valid.(2)
        ((q "k2" ==: keys.(2)) &: (q "qualnz" ==: (amount.(2) <>: zero 64))))
    ; local "published_snapshot" (if_ accepted.(2) (q "latest" ==: after.(2)))
    ; local "valid_in_flight" ((q "v0" ==: valid.(0)) &: (q "v1" ==: valid.(1)))
    ; local "early_metadata" (if_ valid.(0) (all
        [ q "k0" ==: keys.(0); q "x0" ==: amount.(0); q "nz0" ==: (amount.(0) <>: zero 64)
        ; q "eq1" ==: (valid.(1) &: (keys.(0) ==: keys.(1)))
        ; q "eq2" ==: (valid.(2) &: (keys.(0) ==: keys.(2))) ]))
    ; local "early_watched_snapshot"
        (if_ (valid.(0) &: watch_age 0) ((including_age1 ==: before.(0))
                     &: if_ accepted.(1) (including_age2 ==: before.(1))))
    ; local "late_metadata" (if_ valid.(1) (all
        [ q "k1" ==: keys.(1); q "x1" ==: amount.(1); q "nz1" ==: (amount.(1) <>: zero 64)
        ; q "eq1q" ==: (valid.(2) &: (keys.(1) ==: keys.(2))) ]))
    ; local "late_watched_snapshot"
        (if_ (valid.(1) &: watch_age 1) ((used ==: before.(1))
            &: if_ hot ((cold ==: before.(2)) &: (q "latest" >=: cold))))
    ; local "next_completion"
        (if_ ((~:(valid.(1))) |: watch_age 1) (dget "answer" ==: accepted.(1))) ]
