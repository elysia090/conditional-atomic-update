let read file =
  let ic=open_in file in
  Fun.protect ~finally:(fun () -> close_in ic) (fun () ->
    let rows=Array.init (1 lsl Ecp5.keyw) (fun _ ->
      let line=input_line ic in
      if String.length line <> 16 ||
         not (String.for_all (function '0'..'9'|'a'..'f'|'A'..'F' -> true | _ -> false) line)
      then failwith "balance row must have 16 hex digits";
      Int64.of_string ("0x" ^ line)) in
    match input_line ic with
    | exception End_of_file -> rows
    | _ -> failwith "more than 8192 rows")
