with Meddb.Types;

package body Meddb.Json is

   procedure Parse (Text : String; Doc : out Document) is
      Pos : Natural := Text'First;

      procedure Fail (Msg : String) is
      begin
         raise Meddb.Error with "JSON: " & Msg & " at offset" &
           Natural'Image (Pos - Text'First);
      end Fail;

      procedure Skip is
      begin
         while Pos <= Text'Last
           and then Text (Pos) in ' ' | ASCII.HT | ASCII.LF | ASCII.CR
         loop
            Pos := Pos + 1;
         end loop;
      end Skip;

      function Peek return Character is
      begin
         Skip;
         if Pos > Text'Last then
            Fail ("unexpected end");
         end if;
         return Text (Pos);
      end Peek;

      procedure Expect (C : Character) is
      begin
         if Peek /= C then
            Fail ("expected '" & C & "'");
         end if;
         Pos := Pos + 1;
      end Expect;

      function Hex4 return Natural is
         V : Natural := 0;
      begin
         if Pos + 3 > Text'Last then
            Fail ("short \u escape");
         end if;
         for I in Pos .. Pos + 3 loop
            V := V * 16;
            case Text (I) is
               when '0' .. '9' => V := V + Character'Pos (Text (I)) - Character'Pos ('0');
               when 'a' .. 'f' => V := V + Character'Pos (Text (I)) - Character'Pos ('a') + 10;
               when 'A' .. 'F' => V := V + Character'Pos (Text (I)) - Character'Pos ('A') + 10;
               when others => Fail ("bad \u escape");
            end case;
         end loop;
         Pos := Pos + 4;
         return V;
      end Hex4;

      procedure Put_Utf8 (S : in out Unbounded_String; Code : Natural) is
      begin
         if Code < 16#80# then
            Append (S, Character'Val (Code));
         elsif Code < 16#800# then
            Append (S, Character'Val (16#C0# + Code / 64));
            Append (S, Character'Val (16#80# + Code mod 64));
         elsif Code < 16#10000# then
            Append (S, Character'Val (16#E0# + Code / 4096));
            Append (S, Character'Val (16#80# + (Code / 64) mod 64));
            Append (S, Character'Val (16#80# + Code mod 64));
         else
            Append (S, Character'Val (16#F0# + Code / 262144));
            Append (S, Character'Val (16#80# + (Code / 4096) mod 64));
            Append (S, Character'Val (16#80# + (Code / 64) mod 64));
            Append (S, Character'Val (16#80# + Code mod 64));
         end if;
      end Put_Utf8;

      function Read_String return Unbounded_String is
         S : Unbounded_String;
      begin
         Expect ('"');
         loop
            if Pos > Text'Last then
               Fail ("unterminated string");
            end if;
            declare
               C : constant Character := Text (Pos);
            begin
               Pos := Pos + 1;
               exit when C = '"';
               if C = '\' then
                  if Pos > Text'Last then
                     Fail ("bad escape");
                  end if;
                  declare
                     E : constant Character := Text (Pos);
                  begin
                     Pos := Pos + 1;
                     case E is
                        when '"' | '\' | '/' => Append (S, E);
                        when 'b' => Append (S, ASCII.BS);
                        when 'f' => Append (S, ASCII.FF);
                        when 'n' => Append (S, ASCII.LF);
                        when 'r' => Append (S, ASCII.CR);
                        when 't' => Append (S, ASCII.HT);
                        when 'u' =>
                           declare
                              Code : Natural := Hex4;
                           begin
                              if Code in 16#D800# .. 16#DBFF#
                                and then Pos + 1 <= Text'Last
                                and then Text (Pos) = '\'
                                and then Text (Pos + 1) = 'u'
                              then
                                 Pos := Pos + 2;
                                 Code := 16#10000# + (Code - 16#D800#) * 1024
                                   + (Hex4 - 16#DC00#);
                              end if;
                              Put_Utf8 (S, Code);
                           end;
                        when others => Fail ("bad escape");
                     end case;
                  end;
               else
                  Append (S, C);
               end if;
            end;
         end loop;
         return S;
      end Read_String;

      function New_Node (K : Kind) return Ref is
         N : Node_Data;
      begin
         N.K := K;
         Doc.Nodes.Append (N);
         return Doc.Nodes.Last_Index;
      end New_Node;

      function Value return Ref;

      function Value return Ref is
         C : constant Character := Peek;
      begin
         case C is
            when '{' =>
               declare
                  Id : constant Ref := New_Node (J_Object);
               begin
                  Pos := Pos + 1;
                  if Peek = '}' then
                     Pos := Pos + 1;
                     return Id;
                  end if;
                  loop
                     if Peek /= '"' then
                        Fail ("expected member name");
                     end if;
                     declare
                        Name : constant Unbounded_String := Read_String;
                        Child : Ref;
                     begin
                        Expect (':');
                        Child := Value;
                        Doc.Nodes (Id).Keys.Append (Name);
                        Doc.Nodes (Id).Children.Append (Child);
                     end;
                     if Peek = ',' then
                        Pos := Pos + 1;
                     else
                        Expect ('}');
                        exit;
                     end if;
                  end loop;
                  return Id;
               end;
            when '[' =>
               declare
                  Id : constant Ref := New_Node (J_Array);
               begin
                  Pos := Pos + 1;
                  if Peek = ']' then
                     Pos := Pos + 1;
                     return Id;
                  end if;
                  loop
                     declare
                        Child : constant Ref := Value;
                     begin
                        Doc.Nodes (Id).Children.Append (Child);
                     end;
                     if Peek = ',' then
                        Pos := Pos + 1;
                     else
                        Expect (']');
                        exit;
                     end if;
                  end loop;
                  return Id;
               end;
            when '"' =>
               declare
                  Id : constant Ref := New_Node (J_String);
                  S  : constant Unbounded_String := Read_String;
               begin
                  Doc.Nodes (Id).Str := S;
                  return Id;
               end;
            when 't' | 'f' | 'n' =>
               declare
                  function Word (W : String) return Boolean is
                    (Pos + W'Length - 1 <= Text'Last
                     and then Text (Pos .. Pos + W'Length - 1) = W);
               begin
                  if Word ("true") then
                     Pos := Pos + 4;
                     return Id : constant Ref := New_Node (J_Bool) do
                        Doc.Nodes (Id).Flag := True;
                     end return;
                  elsif Word ("false") then
                     Pos := Pos + 5;
                     return New_Node (J_Bool);
                  elsif Word ("null") then
                     Pos := Pos + 4;
                     return New_Node (J_Null);
                  end if;
                  Fail ("bad literal");
                  return 1;
               end;
            when '-' | '0' .. '9' =>
               declare
                  Start : constant Positive := Pos;
                  Id    : Ref;
               begin
                  while Pos <= Text'Last
                    and then Text (Pos) in '-' | '+' | '.' | 'e' | 'E' | '0' .. '9'
                  loop
                     Pos := Pos + 1;
                  end loop;
                  Id := New_Node (J_Number);
                  Doc.Nodes (Id).Str := To_Unbounded_String (Text (Start .. Pos - 1));
                  Doc.Nodes (Id).Num := Types.To_Float (Text (Start .. Pos - 1));
                  return Id;
               exception
                  when Constraint_Error =>
                     Fail ("bad number");
                     return 1;
               end;
            when 'N' | 'I' =>
               --  Python's json.dumps writes NaN / Infinity; accept them.
               declare
                  Id : constant Ref := New_Node (J_Number);
               begin
                  if Pos + 2 <= Text'Last and then Text (Pos .. Pos + 2) = "NaN" then
                     Pos := Pos + 3;
                     Doc.Nodes (Id).Num := 0.0;
                     Doc.Nodes (Id).K := J_Null;
                  elsif Pos + 7 <= Text'Last and then Text (Pos .. Pos + 7) = "Infinity" then
                     Pos := Pos + 8;
                     Doc.Nodes (Id).Num := Long_Float'Last;
                  else
                     Fail ("unexpected character");
                  end if;
                  return Id;
               end;
            when others =>
               Fail ("unexpected character '" & C & "'");
               return 1;
         end case;
      end Value;

      Top : Ref;
   begin
      Doc.Nodes.Clear;
      Top := Value;
      pragma Assert (Top = 1);
      Skip;
      if Pos <= Text'Last then
         Fail ("trailing characters");
      end if;
   end Parse;

   function Root (Doc : Document) return Ref is
   begin
      if Doc.Nodes.Is_Empty then
         raise Meddb.Error with "JSON: empty document";
      end if;
      return 1;
   end Root;

   function Kind_Of (Doc : Document; Node : Ref) return Kind is
     (Doc.Nodes (Node).K);

   function Length (Doc : Document; Node : Ref) return Natural is
     (Natural (Doc.Nodes (Node).Children.Length));

   function Element (Doc : Document; Node : Ref; Index : Positive) return Ref is
   begin
      if Index > Length (Doc, Node) then
         raise Meddb.Error with "JSON: index out of range";
      end if;
      return Doc.Nodes (Node).Children (Index);
   end Element;

   function Key (Doc : Document; Node : Ref; Index : Positive) return String is
   begin
      if Doc.Nodes (Node).K /= J_Object or else Index > Length (Doc, Node) then
         return "";
      end if;
      return To_String (Doc.Nodes (Node).Keys (Index));
   end Key;

   function Find (Doc : Document; Node : Ref; Name : String) return Natural is
   begin
      if Doc.Nodes (Node).K /= J_Object then
         return 0;
      end if;
      for I in 1 .. Length (Doc, Node) loop
         if To_String (Doc.Nodes (Node).Keys (I)) = Name then
            return Doc.Nodes (Node).Children (I);
         end if;
      end loop;
      return 0;
   end Find;

   function Has (Doc : Document; Node : Ref; Name : String) return Boolean is
     (Find (Doc, Node, Name) /= 0);

   function Member (Doc : Document; Node : Ref; Name : String) return Ref is
      Hit : constant Natural := Find (Doc, Node, Name);
   begin
      if Hit = 0 then
         raise Meddb.Error with "JSON: missing member """ & Name & """";
      end if;
      return Hit;
   end Member;

   function Number (Doc : Document; Node : Ref) return Long_Float is
      N : Node_Data renames Doc.Nodes (Node);
   begin
      case N.K is
         when J_Number => return N.Num;
         when J_Bool => return (if N.Flag then 1.0 else 0.0);
         when J_String => return Types.To_Float (To_String (N.Str));
         when others => raise Meddb.Error with "JSON: not a number";
      end case;
   exception
      when Constraint_Error =>
         raise Meddb.Error with "JSON: not a number";
   end Number;

   function Text (Doc : Document; Node : Ref) return String is
      N : Node_Data renames Doc.Nodes (Node);
   begin
      case N.K is
         when J_String | J_Number => return To_String (N.Str);
         when J_Bool => return (if N.Flag then "true" else "false");
         when others => return "";
      end case;
   end Text;

   function Bool (Doc : Document; Node : Ref) return Boolean is
     (Doc.Nodes (Node).K = J_Bool and then Doc.Nodes (Node).Flag);

   function Number_Or
     (Doc : Document; Node : Ref; Name : String; Default : Long_Float)
      return Long_Float
   is
      Hit : constant Natural := Find (Doc, Node, Name);
   begin
      if Hit = 0 or else Doc.Nodes (Hit).K = J_Null then
         return Default;
      end if;
      return Number (Doc, Hit);
   end Number_Or;

   function Text_Or
     (Doc : Document; Node : Ref; Name : String; Default : String := "")
      return String
   is
      Hit : constant Natural := Find (Doc, Node, Name);
   begin
      if Hit = 0 or else Doc.Nodes (Hit).K = J_Null then
         return Default;
      end if;
      return Text (Doc, Hit);
   end Text_Or;

end Meddb.Json;
