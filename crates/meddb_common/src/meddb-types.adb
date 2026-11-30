with Ada.Strings.Fixed;
with Ada.Text_IO;

package body Meddb.Types is

   --  Volatile so 0.0 / Zero_Hack yields a quiet NaN at run time.
   Zero_Hack : Long_Float := 0.0 with Volatile;
   pragma Warnings (Off, Zero_Hack);

   function Trim (S : String) return String is
   begin
      return Ada.Strings.Fixed.Trim (S, Ada.Strings.Both);
   end Trim;

   function To_Float (S : String) return Long_Float is
      T     : constant String := Trim (S);
      Buf   : String (1 .. T'Length + 4);
      Last  : Natural := 0;
      Digit : Boolean := False;
      Dot   : Boolean := False;
      Exp   : Boolean := False;

      procedure Put (C : Character) is
      begin
         Last := Last + 1;
         Buf (Last) := C;
      end Put;
   begin
      if T'Length = 0 then
         raise Constraint_Error with "empty number";
      end if;
      declare
         Lower : String := T;
      begin
         for C of Lower loop
            if C in 'A' .. 'Z' then
               C := Character'Val (Character'Pos (C) + 32);
            end if;
         end loop;
         if Lower in "nan" | "+nan" | "-nan" then
            return 0.0 / Zero_Hack;
         elsif Lower in "inf" | "+inf" | "infinity" | "+infinity" then
            return Long_Float'Last;
         elsif Lower in "-inf" | "-infinity" then
            return Long_Float'First;
         end if;
      end;
      for I in T'Range loop
         declare
            C : constant Character := T (I);
         begin
            case C is
               when '0' .. '9' =>
                  Digit := True;
                  Put (C);
               when '+' | '-' =>
                  if I = T'First or else T (I - 1) in 'e' | 'E' then
                     if C = '-' then
                        Put (C);
                     end if;
                  else
                     raise Constraint_Error with "bad sign";
                  end if;
               when '.' =>
                  if Dot or else Exp then
                     raise Constraint_Error with "bad point";
                  end if;
                  if not Digit then
                     Put ('0');
                  end if;
                  Put ('.');
                  Dot := True;
                  if I = T'Last or else T (I + 1) not in '0' .. '9' then
                     Put ('0');
                  end if;
               when 'e' | 'E' =>
                  if Exp or else not Digit then
                     raise Constraint_Error with "bad exponent";
                  end if;
                  if not Dot then
                     Put ('.');
                     Put ('0');
                     Dot := True;
                  end if;
                  Put ('E');
                  Exp := True;
               when others =>
                  raise Constraint_Error with "bad character";
            end case;
         end;
      end loop;
      if not Digit then
         raise Constraint_Error with "no digits";
      end if;
      return Long_Float'Value (Buf (1 .. Last));
   end To_Float;

   function Format_Number (X : Long_Float; Aft : Positive := 6) return String is
      package FIO is new Ada.Text_IO.Float_IO (Long_Float);
      Buf : String (1 .. 64);
   begin
      if X /= X then
         return "NaN";
      end if;
      if X = Long_Float'Floor (X)
        and then abs X < 1.0e15
      then
         return Trim (Long_Long_Integer'Image (Long_Long_Integer (X)));
      end if;
      if X > Long_Float'Last then
         return "Inf";
      elsif X < Long_Float'First then
         return "-Inf";
      elsif abs X >= 1.0e15 then
         --  fixed notation would overflow the buffer for large exponents
         FIO.Put (Buf, X, Aft => Aft, Exp => 3);
         return Trim (Buf);
      end if;
      FIO.Put (Buf, X, Aft => Aft, Exp => 0);
      return Trim (Buf);
   end Format_Number;

   procedure Add_Channel (Rec : in out Recording; Item : Channel) is
   begin
      Rec.Channels.Append (Item);
      Rec.Samples.Append (Sample_Vectors.Empty_Vector);
   end Add_Channel;

   procedure Set_Samples
     (Rec   : in out Recording;
      Index : Positive;
      Data  : Sample_Vectors.Vector)
   is
      Item : Channel := Rec.Channels (Index);
   begin
      Rec.Samples.Replace_Element (Index, Data);
      Item.Loaded := not Data.Is_Empty;
      Rec.Channels.Replace_Element (Index, Item);
   end Set_Samples;

   function Loaded_Count (Rec : Recording) return Natural is
      N : Natural := 0;
   begin
      for Ch of Rec.Channels loop
         if Ch.Loaded then
            N := N + 1;
         end if;
      end loop;
      return N;
   end Loaded_Count;

   procedure Decide_Load
     (File_Duration : Long_Float;
      Rate          : Long_Float;
      Req           : Read_Request;
      Do_Load       : out Boolean;
      Span          : out Long_Float)
   is
      Remaining : Long_Float;
      Wanted    : Long_Float;
      Cap       : Long_Float;
   begin
      Do_Load := False;
      Span := 0.0;
      if File_Duration <= 0.0 then
         return;
      end if;
      Remaining := File_Duration - Req.Start;
      if Remaining <= 0.0 then
         return;
      end if;
      if Req.Duration > 0.0 then
         Wanted := Long_Float'Min (Req.Duration, Remaining);
      elsif Req.Full then
         Wanted := Remaining;
      else
         if Rate > Fast_Rate_Hz then
            return;
         end if;
         Wanted := Long_Float'Min (Default_Window_Seconds, Remaining);
      end if;
      if Rate > 0.0 then
         Cap := Long_Float (Max_Loaded_Samples) / Rate;
         if Wanted > Cap then
            Wanted := Cap;
         end if;
      end if;
      if Wanted <= 0.0 then
         return;
      end if;
      Do_Load := True;
      Span := Wanted;
   end Decide_Load;

   function Start_Index
     (Rate       : Long_Float;
      Start_Time : Long_Float) return Long_Long_Integer
   is
   begin
      if Rate <= 0.0 or else Start_Time <= 0.0 then
         return 0;
      end if;
      return Long_Long_Integer (Long_Float'Floor (Start_Time * Rate));
   end Start_Index;

   function Sample_Count
     (Rate       : Long_Float;
      Span       : Long_Float;
      Available  : Long_Long_Integer;
      Start_Time : Long_Float) return Long_Long_Integer
   is
      Origin : constant Long_Long_Integer := Start_Index (Rate, Start_Time);
      Count  : Long_Long_Integer;
      Left   : Long_Long_Integer;
   begin
      if Rate <= 0.0 or else Span <= 0.0 or else Available <= 0 then
         return 0;
      end if;
      if Origin >= Available then
         return 0;
      end if;
      Count := Long_Long_Integer (Long_Float'Rounding (Span * Rate));
      if Count < 1 then
         Count := 1;
      end if;
      Left := Available - Origin;
      if Count > Left then
         Count := Left;
      end if;
      return Count;
   end Sample_Count;

end Meddb.Types;
