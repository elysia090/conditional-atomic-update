open Hardcaml
open Signal

let fmt = Printf.sprintf
let indices n = List.init n Fun.id
let named s x = x -- s
let dataw, keyw = 64, 13
let str name value = Parameter.create ~name ~value:(String value)
let num name value = Parameter.create ~name ~value:(Int value)
let vector name bits =
  Parameter.create ~name ~value:(Bit_vector (Logic.Bit_vector.of_string bits))
let const n x = Bits.of_int ~width:n x |> Bits.to_string

let lut4 f =
  List.fold_left (fun table i ->
    let at j = i land (1 lsl j) <> 0 in
    if f (at 0) (at 1) (at 2) (at 3) then table lor (1 lsl i) else table
  ) 0 (List.init 16 Fun.id)

let propagate = lut4 (fun a b c d -> a <> (if d then b else c))
let two_equal_pairs = lut4 (fun a b c d -> a=b && c=d)
let accepted_match = lut4 (fun a b c _ -> a=b && c)
(* D=1 on this real input. When inactive the LUT2 cofactor is constant 1;
   thus the qualifier kills the response, not the native sum itself. *)
let active_or_fail = lut4 (fun _ _ c d -> c=d)

let check_carry () =
  if propagate <> 0x665a then failwith "unexpected INIT pin ordering";
  List.iter (fun i ->
    let at j = i land (1 lsl j) <> 0 in
    let a=at 0 and b=at 1 and c=at 2 and d=at 3 in
    let src=if d then b else c in
    let p=propagate land (1 lsl i) <> 0 in
    let g=propagate land (1 lsl (i land 3)) <> 0 in
    List.iter (fun cin ->
      let cout=if p then cin else g in
      if cout<>((a&&src)||(a&&cin)||(src&&cin)) || (p<>cin)<>((a<>src)<>cin)
      then failwith "polarity or carry cofactor")
    [false;true]
  ) (List.init 16 Fun.id)

let instance kind name parameters inputs ports =
  let io =
    Instantiation.create () ~name:kind ~instance:name ~parameters ~inputs
      ~outputs:(List.map (fun p -> p, 1) ports)
  in
  fun p -> Base.Map.find_exn io p

(* Bit 0 starts with CIN of the previous pair. LUT2 is the low cofactor
   of each LUT4 INIT.  No behavioral add/mux is used in either carry row. *)
let carry name ~(lo : int * string) ~(hi : int * string) cin (a,b,c,d) (e,f,g,h) =
  let init i (tt,inject) =
    [vector (fmt "INIT%d" i) (const 16 tt); str (fmt "INJECT1_%d" i) inject]
  in
  instance "CCU2C" name (init 0 lo @ init 1 hi)
    [ "CIN",cin; "A0",a; "B0",b; "C0",c; "D0",d
    ; "A1",e; "B1",f; "C1",g; "D1",h ]
    ["S0";"S1";"COUT"]

(* 28 essential input wires into a 4-input LUT-only cone need at least
   ceil((28-1)/3)=9 cells. Construct exactly nine on each prep path. *)
let age_match name ~key ~old ~current_valid ~previous_valid =
  let cell role tt (a,b,c,d) =
    (instance "LUT4" (name^role) [vector "INIT" (const 16 tt)]
       ["A",a;"B",b;"C",c;"D",d] ["Z"]) "Z"
  in
  let p i =
    let j=2*i in
    cell (fmt "_pair_%d" i) two_equal_pairs
      (bit key j,bit old j,bit key (j+1),bit old (j+1))
  in
  let final_bit=lut4 (fun a b c d -> a=b && c && d) in
  let last=cell "_last" final_bit
      (bit key 12, bit old 12, current_valid, previous_valid) in
  let and4=lut4 (fun a b c d -> a&&b&&c&&d) in
  let low=cell "_merge_low" and4 (p 0,p 1,p 2,p 3) in
  cell "_merge_all" and4 (low,p 4,p 5,last)

let preload clk name sel cold hot =
  let op = instance "TRELLIS_FF" name
      [ str "CEMUX" "1"; str "GSR" "DISABLED"; str "REGSET" "RESET"
      ; str "LSRMODE" "PRLD"; str "SRMODE" "LSR_OVER_CE" ]
      [ "CLK",clk; "CE",vdd; "DI",cold; "M",hot; "LSR",sel ] ["Q"]
  in
  op "Q"

let read_enable ~key ~writer ~accepted ~req ~reset =
  let c = ref vdd in
  let pair n = bit key n, bit writer n, bit key (n+1), bit writer (n+1) in
  List.iter (fun j ->
    let op=carry (fmt "ce_pair_%d" j) ~lo:(two_equal_pairs,"YES") ~hi:(two_equal_pairs,"YES")
              !c (pair (4*j)) (pair (4*j+2)) in
    c := op "COUT"
  ) (indices 3);
  let op=carry "ce_qualify" ~lo:(accepted_match,"YES") ~hi:(active_or_fail,"NO") !c
      (bit key 12,bit writer 12,accepted,gnd) (vdd,gnd,req &: ~:reset,vdd) in
  let out=carry "ce_output" ~lo:(0xffff,"NO") ~hi:(0x0000,"NO") (op "COUT")
      (gnd,gnd,gnd,gnd) (gnd,gnd,gnd,gnd) in
  out "S0"

let sum name ~amount ~raw ~saved ~sel =
  let c=ref gnd in
  let pins j=bit amount j,bit saved j,bit raw j,sel in
  let result = List.concat_map (fun j ->
    let op=carry (fmt "%s_%d" name j) ~lo:(propagate,"NO") ~hi:(propagate,"NO")
                  !c (pins (2*j)) (pins (2*j+1)) in
    c := op "COUT"; [op "S0";op "S1"]
  ) (indices (dataw/2)) in
  concat_lsb result,!c

let accept name ~active cin =
  let op=carry name ~lo:(active_or_fail,"NO") ~hi:(0xffff,"NO") cin
      (vdd,gnd,active,vdd) (gnd,gnd,gnd,gnd) in
  op "S1"

(* Direct-depth x2 planes. ADDR[13:1] selects a key in this mode.
   Port A only writes, port B only reads; its native OUTREG is the e1 edge.
   Fixed inactive controls and image bit ordering are part of this contract. *)
let read_ram ~clock ~read ~write ~key ~writer ~update balances =
  let image = Array.map Int64.lognot balances in
  let initplane plane frame =
    let s=Bytes.make 320 '0' in
    List.iter (fun k ->
      let lane=k mod 8 in
      let address=20*(k/8)+2*lane+(if lane>=4 then 1 else 0) in
      let h=image.(128*frame+k) in
      List.iter (fun j ->
        let b=Int64.logand (Int64.shift_right_logical h (2*plane+j)) 1L in
        if b=1L then Bytes.set s (319-address-j) '1'
      ) [0;1]
    ) (indices 128);
    vector (fmt "INITVAL_%02X" frame) (Bytes.to_string s)
  in
  let site plane =
    let params =
      [ num "DATA_WIDTH_A" 2; num "DATA_WIDTH_B" 2
      ; str "REGMODE_A" "NOREG"; str "REGMODE_B" "OUTREG"
      ; str "WRITEMODE_A" "NORMAL"; str "WRITEMODE_B" "NORMAL"
      ; str "RESETMODE" "ASYNC"; str "ASYNC_RESET_RELEASE" "ASYNC"
      ; str "CSDECODE_A" "0b000"; str "CSDECODE_B" "0b000"
      ; str "CLKAMUX" "CLKA"; str "CLKBMUX" "CLKB"; str "GSR" "DISABLED" ]
      @ List.map (initplane plane) (indices 64)
    in
    let bits prefix n get=List.init n (fun j -> fmt "%s%d" prefix j,get j) in
    let addr x j=if j=0 then gnd else bit x (j-1) in
    let pins =
      [ "CEA",vdd; "CEB",read; "OCEA",vdd; "OCEB",vdd
      ; "CLKA",clock; "CLKB",clock; "WEA",write; "WEB",gnd; "RSTA",gnd; "RSTB",gnd ]
      @ bits "ADA" 14 (addr writer) @ bits "ADB" 14 (addr key)
      @ bits "DIA" 18 (fun j -> if j<2 then bit update (2*plane+j) else gnd)
      @ bits "DIB" 18 (fun _ -> gnd)
      @ bits "CSA" 3 (fun _ -> gnd) @ bits "CSB" 3 (fun _ -> gnd)
    in
    let port=instance "DP16KD" (fmt "ram_%d" plane) params pins ["DOB0";"DOB1"] in
    [port "DOB0";port "DOB1"]
  in
  concat_lsb (List.concat_map site (indices 32))
