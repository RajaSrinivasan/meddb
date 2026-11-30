with Ada.Containers.Generic_Array_Sort;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;
with Interfaces;

with Meddb.Mini_Xml;

package body Meddb.Xdf is

   use Ada.Strings.Unbounded;
   use Ada.Streams;
   use Interfaces;
   use type Ada.Containers.Count_Type;
   use type Types.Sample_Vectors.Vector;

   package Xml renames Meddb.Mini_Xml;
   use type Xml.Node;

   Zero_Hack : Long_Float := 0.0 with Volatile;
   pragma Warnings (Off, Zero_Hack);
   function NaN return Long_Float is (0.0 / Zero_Hack);

   type Value_Format is
     (F_Int8, F_Int16, F_Int32, F_Int64, F_Float32, F_Double64, F_String);

   type Stream is record
      Id            : Unsigned_32 := 0;
      Name          : Unbounded_String;
      Kind          : Unbounded_String;
      Format_Text   : Unbounded_String;
      Format        : Value_Format := F_Float32;
      Count         : Natural := 0;
      Srate         : Long_Float := 0.0;
      Labels        : Types.String_Vectors.Vector;
      Units         : Types.String_Vectors.Vector;
      Stamps        : Types.Sample_Vectors.Vector;
      Values        : Types.Sample_List.Vector;
      Strings       : Types.String_Vectors.Vector;
      Clock_Times   : Types.Sample_Vectors.Vector;
      Clock_Values  : Types.Sample_Vectors.Vector;
      Last_Stamp    : Long_Float := 0.0;
      Effective     : Long_Float := 0.0;
      Clock_Ranges  : Natural := 0;
      Jitter_Segs   : Natural := 0;
      Has_Footer    : Boolean := False;
      Display       : Unbounded_String;
   end record;

   function Tdiff (S : Stream) return Long_Float is
     (if S.Srate > 0.0 then 1.0 / S.Srate else 0.0);

   function Is_Regular (S : Stream) return Boolean is
     (S.Format /= F_String and then S.Srate > 0.0);

   package Stream_Vectors is new Ada.Containers.Vectors (Positive, Stream);

   ---------------------------------------------------------------------
   --  Byte access within one chunk
   ---------------------------------------------------------------------

   type Bytes_Access is access Stream_Element_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Stream_Element_Array, Bytes_Access);

   Truncated : exception;

   type Cursor_T is record
      Buf  : Bytes_Access;
      Pos  : Stream_Element_Offset := 1;
      Last : Stream_Element_Offset := 0;
   end record;

   procedure Need (C : Cursor_T; N : Stream_Element_Offset) is
   begin
      if C.Pos + N - 1 > C.Last then
         raise Meddb.Error with "XDF: chunk content is shorter than its fields";
      end if;
   end Need;

   function U8 (C : in out Cursor_T) return Unsigned_8 is
   begin
      Need (C, 1);
      C.Pos := C.Pos + 1;
      return Unsigned_8 (C.Buf (C.Pos - 1));
   end U8;

   function U64_N (C : in out Cursor_T; N : Stream_Element_Offset) return Unsigned_64 is
      R : Unsigned_64 := 0;
   begin
      Need (C, N);
      for K in reverse 0 .. N - 1 loop
         R := Shift_Left (R, 8) or Unsigned_64 (C.Buf (C.Pos + K));
      end loop;
      C.Pos := C.Pos + N;
      return R;
   end U64_N;

   function U32 (C : in out Cursor_T) return Unsigned_32 is
     (Unsigned_32 (U64_N (C, 4)));

   function To_F32 is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);
   function To_F64 is new Ada.Unchecked_Conversion (Unsigned_64, IEEE_Float_64);
   function To_I64 is new Ada.Unchecked_Conversion (Unsigned_64, Integer_64);

   function F64 (C : in out Cursor_T) return Long_Float is
     (Long_Float (To_F64 (U64_N (C, 8))));

   function Varlen (C : in out Cursor_T) return Unsigned_64 is
      N : constant Unsigned_8 := U8 (C);
   begin
      case N is
         when 1 => return Unsigned_64 (U8 (C));
         when 4 => return U64_N (C, 4);
         when 8 => return U64_N (C, 8);
         when others =>
            raise Meddb.Error with "XDF: invalid variable-length integer size" &
              Unsigned_8'Image (N);
      end case;
   end Varlen;

   function Text_Of (C : in out Cursor_T; N : Stream_Element_Offset) return String is
      R : String (1 .. Natural (N));
   begin
      Need (C, N);
      for K in 0 .. N - 1 loop
         R (Positive (K + 1)) := Character'Val (Natural (C.Buf (C.Pos + K)));
      end loop;
      C.Pos := C.Pos + N;
      return R;
   end Text_Of;

   function Value (C : in out Cursor_T; F : Value_Format) return Long_Float is
   begin
      case F is
         when F_Int8 =>
            declare
               V : constant Unsigned_8 := U8 (C);
            begin
               return Long_Float (if V >= 128 then Integer (V) - 256 else Integer (V));
            end;
         when F_Int16 =>
            declare
               V : constant Unsigned_64 := U64_N (C, 2);
            begin
               return Long_Float
                 (if V >= 32768 then Long_Long_Integer (V) - 65536 else Long_Long_Integer (V));
            end;
         when F_Int32 =>
            declare
               V : constant Unsigned_64 := U64_N (C, 4);
            begin
               return Long_Float
                 (if V >= 2**31 then Long_Long_Integer (V) - 2**32 else Long_Long_Integer (V));
            end;
         when F_Int64 =>
            return Long_Float (To_I64 (U64_N (C, 8)));
         when F_Float32 =>
            return Long_Float (To_F32 (U32 (C)));
         when F_Double64 =>
            return F64 (C);
         when F_String =>
            return 0.0;
      end case;
   end Value;

   ---------------------------------------------------------------------
   --  Small numeric helpers
   ---------------------------------------------------------------------

   type Float_Array is array (Positive range <>) of Long_Float;
   procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, Long_Float, Float_Array);

   function Median (V : Float_Array) return Long_Float is
      S : Float_Array := V;
      N : constant Natural := S'Length;
   begin
      if N = 0 then
         return 0.0;
      end if;
      Sort (S);
      if N mod 2 = 1 then
         return S (S'First + N / 2);
      end if;
      return (S (S'First + N / 2 - 1) + S (S'First + N / 2)) / 2.0;
   end Median;

   type Bool_Array is array (Positive range <>) of Boolean;

   --  pyxdf _segment_clock_diff
   function Glitches (D : Float_Array; Stds, Secs : Long_Float) return Bool_Array is
      R   : Bool_Array (D'Range) := (others => False);
      Med : constant Long_Float := Median (D);
      Dev : Float_Array (D'Range);
      Mad : Long_Float;
   begin
      for I in D'Range loop
         Dev (I) := abs (D (I) - Med);
      end loop;
      Mad := Median (Dev) + Long_Float'Model_Epsilon;
      for I in D'Range loop
         R (I) := abs ((D (I) - Med) / Mad) > Stds and then Dev (I) > Secs;
      end loop;
      return R;
   end Glitches;

   type Range_T is record
      First, Last : Positive;
   end record;
   package Range_Vectors is new Ada.Containers.Vectors (Positive, Range_T);

   --  pyxdf _detect_clock_resets: index ranges (inclusive) of clock offsets
   --  between resets.
   function Clock_Segments (S : Stream) return Range_Vectors.Vector is
      N      : constant Natural := Natural (S.Clock_Times.Length);
      Result : Range_Vectors.Vector;
   begin
      if N <= 1 then
         Result.Append ((1, Positive'Max (N, 1)));
         return Result;
      end if;
      declare
         Td, Vd : Float_Array (1 .. N - 1);
         Start  : Positive := 1;
      begin
         for I in 1 .. N - 1 loop
            Td (I) := S.Clock_Times (I + 1) - S.Clock_Times (I);
            Vd (I) := S.Clock_Values (I + 1) - S.Clock_Values (I);
         end loop;
         declare
            Tg : constant Bool_Array := Glitches (Td, 5.0, 5.0);
            Vg : constant Bool_Array := Glitches (Vd, 10.0, 1.0);
         begin
            for I in 1 .. N - 1 loop
               if Td (I) < 0.0 or else (Tg (I) and then Vg (I)) then
                  Result.Append ((Start, I));
                  Start := I + 1;
               end if;
            end loop;
         end;
         Result.Append ((Start, N));
      end;
      return Result;
   end Clock_Segments;

   --  pyxdf _robust_fit: Huber regression by ADMM (rho = 1, 1000 iterations)
   --  of value = a + b * time, with pyxdf's winsor scaling.
   procedure Robust_Fit
     (Times, Values : Float_Array; A, B : out Long_Float)
   is
      W      : constant Long_Float := 0.0001;
      N      : constant Natural := Times'Length;
      X1     : Float_Array (1 .. N);
      Y      : Float_Array (1 .. N);
      U, Zmu : Float_Array (1 .. N) := (others => 0.0);
      Offset : Long_Float := Long_Float'Last;
      S1, S2 : Long_Float := 0.0;
      Det    : Long_Float;
      I00, I01, I11 : Long_Float;
      C0, C1 : Long_Float := 0.0;
   begin
      for K in 1 .. N loop
         X1 (K) := Times (Times'First + K - 1) / W;
         Y (K) := Values (Values'First + K - 1) / W;
         Offset := Long_Float'Min (Offset, X1 (K));
      end loop;
      for K in 1 .. N loop
         X1 (K) := X1 (K) - Offset;
         S1 := S1 + X1 (K);
         S2 := S2 + X1 (K) * X1 (K);
      end loop;
      Det := Long_Float (N) * S2 - S1 * S1;
      if Det <= 0.0 then
         raise Constraint_Error;
      end if;
      I00 := S2 / Det;
      I01 := -S1 / Det;
      I11 := Long_Float (N) / Det;
      for Iter in 1 .. 1000 loop
         declare
            R0, R1 : Long_Float := 0.0;
         begin
            for K in 1 .. N loop
               R0 := R0 + (Y (K) + Zmu (K));
               R1 := R1 + X1 (K) * (Y (K) + Zmu (K));
            end loop;
            C0 := I00 * R0 + I01 * R1;
            C1 := I01 * R0 + I11 * R1;
            for K in 1 .. N loop
               declare
                  D : constant Long_Float := C0 + C1 * X1 (K) - Y (K) + U (K);
               begin
                  U (K) := Long_Float'Max (-2.0, Long_Float'Min (2.0, D)) / 2.0;
                  Zmu (K) := D - 2.0 * U (K);
               end;
            end loop;
         end;
      end loop;
      C0 := C0 - C1 * Offset;
      A := C0 * W;
      B := C1;
   end Robust_Fit;

   procedure Synchronize (S : in out Stream) is
      N_Ts   : constant Natural := Natural (S.Stamps.Length);
      Ranges : Range_Vectors.Vector;
      type Coef is record
         A, B : Long_Float := 0.0;
      end record;
      package Coef_Vectors is new Ada.Containers.Vectors (Positive, Coef);
      Coefs  : Coef_Vectors.Vector;
      Ts_Start : Positive := 1;
   begin
      if N_Ts = 0 or else S.Clock_Times.Is_Empty then
         return;
      end if;
      Ranges := Clock_Segments (S);
      for R of Ranges loop
         if R.First /= R.Last then
            declare
               T, V : Float_Array (1 .. R.Last - R.First + 1);
               C    : Coef;
            begin
               for K in T'Range loop
                  T (K) := S.Clock_Times (R.First + K - 1);
                  V (K) := S.Clock_Values (R.First + K - 1);
               end loop;
               begin
                  Robust_Fit (T, V, C.A, C.B);
               exception
                  when Constraint_Error =>
                     C := (0.0, 0.0);
               end;
               Coefs.Append (C);
            end;
         else
            Coefs.Append ((S.Clock_Values (R.First), 0.0));
         end if;
      end loop;
      S.Clock_Ranges := Natural (Ranges.Length);
      if Ranges.Length = 1 then
         for K in 1 .. N_Ts loop
            S.Stamps (K) := S.Stamps (K) + Coefs (1).A + Coefs (1).B * S.Stamps (K);
         end loop;
         return;
      end if;
      for I in Ranges.First_Index .. Ranges.Last_Index loop
         exit when Ts_Start > N_Ts;
         declare
            R       : constant Range_T := Ranges (I);
            Ts_Stop : Natural := N_Ts;   --  inclusive
         begin
            if R.Last < Natural (S.Clock_Times.Length) then
               declare
                  End_T  : constant Long_Float := S.Clock_Times (R.Last);
                  Next_T : constant Long_Float := S.Clock_Times (R.Last + 1);
               begin
                  --  break at the first stamp closer to the next segment
                  Ts_Stop := Ts_Start - 1;
                  for K in Ts_Start .. N_Ts loop
                     exit when not (abs (S.Stamps (K) - End_T) < abs (S.Stamps (K) - Next_T));
                     Ts_Stop := K;
                  end loop;
               end;
            end if;
            for K in Ts_Start .. Ts_Stop loop
               S.Stamps (K) := S.Stamps (K) + Coefs (I).A + Coefs (I).B * S.Stamps (K);
            end loop;
            Ts_Start := Ts_Stop + 1;
         end;
      end loop;
   end Synchronize;

   --  pyxdf _jitter_removal for regularly sampled streams.
   procedure Dejitter (S : in out Stream) is
      N        : constant Natural := Natural (S.Stamps.Length);
      Thresh   : constant Long_Float := Long_Float'Max (1.0, 500.0 * Tdiff (S));
      Start    : Positive := 1;
      Sum_N    : Long_Float := 0.0;
      Sum_D    : Long_Float := 0.0;

      procedure Fit (First, Last : Positive) is
         M     : constant Natural := Last - First + 1;
         Mean  : Long_Float := 0.0;
         Num   : Long_Float := 0.0;
         Slope : Long_Float;
         Mid   : constant Long_Float := Long_Float (M - 1) / 2.0;
      begin
         S.Jitter_Segs := S.Jitter_Segs + 1;
         if M <= 1 then
            return;
         end if;
         for K in First .. Last loop
            Mean := Mean + S.Stamps (K);
         end loop;
         Mean := Mean / Long_Float (M);
         for K in First .. Last loop
            Num := Num + (Long_Float (K - First) - Mid) * (S.Stamps (K) - Mean);
         end loop;
         Slope := Num / (Long_Float (M) * (Long_Float (M) ** 2 - 1.0) / 12.0);
         for K in First .. Last loop
            S.Stamps (K) := Mean + Slope * (Long_Float (K - First) - Mid);
         end loop;
         Sum_N := Sum_N + Long_Float (M - 1);
         Sum_D := Sum_D + (S.Stamps (Last) - S.Stamps (First));
      end Fit;
   begin
      if N = 0 or else not Is_Regular (S) then
         return;
      end if;
      for K in 1 .. N - 1 loop
         if abs (S.Stamps (K + 1) - S.Stamps (K)) > Thresh then
            Fit (Start, K);
            Start := K + 1;
         end if;
      end loop;
      Fit (Start, N);
      if Sum_D > 0.0 then
         S.Effective := Sum_N / Sum_D;
      end if;
   end Dejitter;

   procedure Effective_Rate (S : in out Stream) is
      N : constant Natural := Natural (S.Stamps.Length);
   begin
      if S.Effective = 0.0 and then Is_Regular (S) and then N > 1
        and then S.Stamps (N) > S.Stamps (1)
      then
         S.Effective := Long_Float (N - 1) / (S.Stamps (N) - S.Stamps (1));
      end if;
   end Effective_Rate;

   ---------------------------------------------------------------------
   --  Header parsing
   ---------------------------------------------------------------------

   function Lower (S : String) return String is
      R : String := S;
   begin
      for C of R loop
         if C in 'A' .. 'Z' then
            C := Character'Val (Character'Pos (C) + 32);
         end if;
      end loop;
      return R;
   end Lower;

   function Unit_Name (U : String) return String is
      L : constant String := Lower (U);
   begin
      if L = "microvolts" or else L = "microvolt" then
         return "uV";
      elsif L = "millivolts" or else L = "millivolt" then
         return "mV";
      elsif L = "volts" or else L = "volt" then
         return "V";
      end if;
      return U;
   end Unit_Name;

   procedure Parse_Header (Text : String; S : in out Stream) is
      Doc  : Xml.Document;
      Info : Xml.Node;
   begin
      Xml.Parse (Text, Doc);
      Info := Xml.Root (Doc);
      S.Name := To_Unbounded_String (Xml.Path_Text (Doc, Info, "name"));
      S.Kind := To_Unbounded_String (Xml.Path_Text (Doc, Info, "type"));
      S.Format_Text := To_Unbounded_String (Lower (Xml.Path_Text (Doc, Info, "channel_format")));
      begin
         S.Count := Natural'Value (Xml.Path_Text (Doc, Info, "channel_count", "0"));
         S.Srate := Types.To_Float (Xml.Path_Text (Doc, Info, "nominal_srate", "0"));
      exception
         when Constraint_Error =>
            raise Meddb.Error with "XDF: bad channel_count or nominal_srate in stream " &
              To_String (S.Name);
      end;
      declare
         F : constant String := To_String (S.Format_Text);
      begin
         if F = "int8" then
            S.Format := F_Int8;
         elsif F = "int16" then
            S.Format := F_Int16;
         elsif F = "int32" then
            S.Format := F_Int32;
         elsif F = "int64" then
            S.Format := F_Int64;
         elsif F = "float32" then
            S.Format := F_Float32;
         elsif F = "double64" or else F = "double" then
            S.Format := F_Double64;
         elsif F = "string" then
            S.Format := F_String;
         else
            raise Meddb.Error with "XDF: unsupported channel_format '" & F &
              "' in stream " & To_String (S.Name);
         end if;
      end;
      declare
         Ch : Xml.Node := Xml.First_Child
           (Doc, Xml.Path (Doc, Info, "desc/channels"), "channel");
      begin
         while Ch /= Xml.No_Node loop
            S.Labels.Append (To_Unbounded_String (Xml.Path_Text (Doc, Ch, "label")));
            S.Units.Append (To_Unbounded_String
              (Unit_Name (Xml.Path_Text (Doc, Ch, "unit"))));
            Ch := Xml.Next_Sibling (Doc, Ch, "channel");
         end loop;
      end;
      if S.Format /= F_String then
         for C in 1 .. S.Count loop
            S.Values.Append (Types.Sample_Vectors.Empty_Vector);
         end loop;
      end if;
   end Parse_Header;

   procedure Read_Samples (C : in out Cursor_T; S : in out Stream) is
      N : constant Unsigned_64 := Varlen (C);
   begin
      for K in 1 .. N loop
         declare
            Flag : constant Unsigned_8 := U8 (C);
            T    : Long_Float;
         begin
            if Flag = 8 then
               T := F64 (C);
            elsif Flag = 0 then
               T := S.Last_Stamp + Tdiff (S);
            else
               raise Meddb.Error with "XDF: bad time-stamp flag in stream " &
                 To_String (S.Name);
            end if;
            S.Last_Stamp := T;
            S.Stamps.Append (T);
            if S.Format = F_String then
               declare
                  Joined : Unbounded_String;
               begin
                  for Ch in 1 .. S.Count loop
                     declare
                        Len : constant Unsigned_64 := Varlen (C);
                     begin
                        if Ch > 1 then
                           Append (Joined, " | ");
                        end if;
                        Append (Joined, Text_Of (C, Stream_Element_Offset (Len)));
                     end;
                  end loop;
                  S.Strings.Append (Joined);
               end;
            else
               for Ch in 1 .. S.Count loop
                  S.Values (Ch).Append (Value (C, S.Format));
               end loop;
            end if;
         end;
      end loop;
   end Read_Samples;

   ---------------------------------------------------------------------
   --  Resampling onto the shared grid
   ---------------------------------------------------------------------

   function Clip (S : String; Max : Positive) return String is
      Flat : String := S;
   begin
      for C of Flat loop
         if C = ASCII.LF or else C = ASCII.CR or else C = ASCII.HT then
            C := ' ';
         end if;
      end loop;
      if Flat'Length <= Max then
         return Flat;
      end if;
      return Flat (Flat'First .. Flat'First + Max - 4) & "...";
   end Clip;


   --  Value of stream channel Ch at time T by linear interpolation between
   --  the neighbouring samples; NaN outside the stream or inside a gap.
   --  J is the search position, kept between calls on an increasing grid.
   function Sample_At
     (S : Stream; Ch : Positive; T : Long_Float; J : in out Natural)
      return Long_Float
   is
      N    : constant Natural := Natural (S.Stamps.Length);
      Per  : constant Long_Float := 1.0 / S.Srate;
      Snap : constant Long_Float := 1.0e-6 * Per;
      V    : Types.Sample_Vectors.Vector renames S.Values (Ch);
   begin
      if N = 0 then
         return NaN;
      end if;
      if J = 0 or else J > N or else S.Stamps (J) > T then
         --  binary search: last J with Stamps (J) <= T
         declare
            Lo : Natural := 0;
            Hi : Natural := N;
         begin
            while Lo < Hi loop
               declare
                  Mid : constant Positive := (Lo + Hi + 1) / 2;
               begin
                  if S.Stamps (Mid) <= T then
                     Lo := Mid;
                  else
                     Hi := Mid - 1;
                  end if;
               end;
            end loop;
            J := Lo;
         end;
      else
         while J < N and then S.Stamps (J + 1) <= T loop
            J := J + 1;
         end loop;
      end if;
      if J = 0 then
         if S.Stamps (1) - T <= 0.5 * Per + Snap then
            return V (1);
         end if;
         return NaN;
      end if;
      if T - S.Stamps (J) <= Snap then
         return V (J);
      end if;
      if J < N then
         declare
            T1 : constant Long_Float := S.Stamps (J + 1);
         begin
            if T1 - T <= Snap then
               return V (J + 1);
            end if;
            if T1 - S.Stamps (J) <= 2.0 * Per then
               return V (J) + (V (J + 1) - V (J)) * (T - S.Stamps (J)) / (T1 - S.Stamps (J));
            end if;
            if T1 - T <= 0.5 * Per then
               return V (J + 1);
            end if;
         end;
      end if;
      if T - S.Stamps (J) <= 0.5 * Per + Snap then
         return V (J);
      end if;
      return NaN;
   end Sample_At;

   procedure Finish
     (Path    : String;
      Req     : Types.Read_Request;
      Streams : in out Stream_Vectors.Vector;
      Header  : String;
      Chunks  : Natural;
      Short   : Boolean;
      Opts    : Options;
      Rec     : out Types.Recording)
   is
      T0, T_End : Long_Float;
      Any       : Boolean := False;
      W0        : constant Long_Float := Long_Float'Max (0.0, Req.Start);
      W1        : Long_Float := W0;
      Loaded    : Boolean := False;
   begin
      Rec := (others => <>);
      Rec.Name := To_Unbounded_String (Ada.Directories.Simple_Name (Path));
      Rec.Format_Name := To_Unbounded_String ("xdf");
      Rec.Source := To_Unbounded_String (Path);
      if Header /= "" then
         declare
            Doc : Xml.Document;
         begin
            Xml.Parse (Header, Doc);
            Rec.Start_Time := To_Unbounded_String
              (Xml.Path_Text (Doc, Xml.Root (Doc), "datetime"));
            Rec.Comments.Append (To_Unbounded_String
              ("XDF version " & Xml.Path_Text (Doc, Xml.Root (Doc), "version", "?") &
               "," & Natural'Image (Chunks) & " chunks," &
               Natural'Image (Natural (Streams.Length)) & " streams"));
         exception
            when Meddb.Error =>
               Rec.Comments.Append (To_Unbounded_String ("file header XML is malformed"));
         end;
      end if;
      if Short then
         Rec.Comments.Append (To_Unbounded_String
           ("file ends inside a chunk (truncated recording); data read up to that point"));
      end if;

      for I in Streams.First_Index .. Streams.Last_Index loop
         if Opts.Synchronize_Clocks then
            Synchronize (Streams (I));
         end if;
         if Opts.Dejitter then
            Dejitter (Streams (I));
         end if;
         Effective_Rate (Streams (I));
      end loop;

      --  Display name: the stream name, plus its type when another stream
      --  has the same name (e.g. NeuroKit's four "Muse" streams).
      for I in Streams.First_Index .. Streams.Last_Index loop
         declare
            Dup : Boolean := False;
         begin
            for J in Streams.First_Index .. Streams.Last_Index loop
               if J /= I and then Streams (J).Name = Streams (I).Name then
                  Dup := True;
               end if;
            end loop;
            Streams (I).Display := Streams (I).Name;
            if Dup and then Streams (I).Kind /= "" then
               Append (Streams (I).Display, " " & To_String (Streams (I).Kind));
            end if;
            if Streams (I).Display = "" then
               Streams (I).Display := To_Unbounded_String
                 ("stream" & Unsigned_32'Image (Streams (I).Id));
            end if;
         end;
      end loop;

      T0 := Long_Float'Last;
      T_End := Long_Float'First;
      for S of Streams loop
         for T of S.Stamps loop
            T0 := Long_Float'Min (T0, T);
            T_End := Long_Float'Max (T_End, T + Tdiff (S));
            Any := True;
         end loop;
      end loop;
      if not Any then
         T0 := 0.0;
         T_End := 0.0;
      end if;
      Rec.Duration := T_End - T0;

      for S of Streams loop
         declare
            N : constant Natural := Natural (S.Stamps.Length);
            Line : Unbounded_String := To_Unbounded_String
              ("stream: id=" & Types.Trim (Unsigned_32'Image (S.Id)) &
               " name=" & To_String (S.Name) &
               " type=" & To_String (S.Kind) &
               " channels=" & Types.Trim (Natural'Image (S.Count)) &
               " format=" & To_String (S.Format_Text) &
               " nominal_srate=" & Types.Format_Number (S.Srate) &
               " samples=" & Types.Trim (Natural'Image (N)));
            Node : Types.Structure_Node;
         begin
            if Is_Regular (S) and then S.Effective > 0.0 then
               Append (Line, " effective_srate=" & Types.Format_Number (S.Effective, 4));
            end if;
            if N > 0 then
               Append (Line, " t=" & Types.Format_Number (S.Stamps (1) - T0, 4) &
                 ".." & Types.Format_Number (S.Stamps (N) - T0, 4) & " s");
            end if;
            Append (Line, " clock_offsets=" &
              Types.Trim (Ada.Containers.Count_Type'Image (S.Clock_Times.Length)));
            if S.Clock_Ranges > 1 then
               Append (Line, " clock_segments=" & Types.Trim (Natural'Image (S.Clock_Ranges)));
            end if;
            if S.Jitter_Segs > 1 then
               Append (Line, " segments=" & Types.Trim (Natural'Image (S.Jitter_Segs)));
            end if;
            if not S.Has_Footer then
               Append (Line, " (no footer)");
            end if;
            Rec.Comments.Append (Line);
            Node.Path := To_Unbounded_String
              ("stream " & Types.Trim (Unsigned_32'Image (S.Id)) & " " &
               To_String (S.Name) & " (" & To_String (S.Kind) & ", " &
               Types.Format_Number (S.Srate) & " Hz)");
            Node.Dtype := S.Format_Text;
            Node.Rank := 2;
            Node.Dims := (Long_Long_Integer (N), Long_Long_Integer (S.Count), 0, 0);
            Node.N_Elements := Long_Long_Integer (N) * Long_Long_Integer (S.Count);
            Rec.Structure.Append (Node);
         end;
      end loop;
      if Any then
         Rec.Comments.Append (To_Unbounded_String
           ("time 0 = LSL time " & Types.Format_Number (T0, 6) & " s" &
            (if Opts.Synchronize_Clocks then " after clock-offset correction" else "") &
            "; numeric streams are resampled to their nominal rate on this axis " &
            "(linear interpolation, NaN outside a stream or in a gap)"));
      end if;

      --  Channels
      for S of Streams loop
         if Is_Regular (S) then
            for Ch in 1 .. S.Count loop
               declare
                  C     : Types.Channel;
                  Label : constant String :=
                    (if Ch <= Natural (S.Labels.Length)
                       and then S.Labels (Ch) /= ""
                     then To_String (S.Labels (Ch))
                     else "ch" & Types.Trim (Natural'Image (Ch)));
                  Do_Load : Boolean;
                  Span  : Long_Float;
                  Grid  : constant Long_Long_Integer :=
                    Long_Long_Integer (Long_Float'Floor (Rec.Duration * S.Srate + 1.0e-6));
                  Count : Long_Long_Integer := 0;
                  Data  : Types.Sample_Vectors.Vector;
                  J     : Natural := 0;
               begin
                  C.Label := To_Unbounded_String (To_String (S.Display) & "/" & Label);
                  if Ch <= Natural (S.Units.Length) then
                     C.Units := S.Units (Ch);
                  end if;
                  C.Sampling_Rate := S.Srate;
                  C.Samples_In_File := Long_Long_Integer (S.Stamps.Length);
                  if S.Stamps.Is_Empty then
                     C.Note := To_Unbounded_String ("empty stream");
                     Types.Add_Channel (Rec, C);
                  else
                     Types.Decide_Load (Rec.Duration, S.Srate, Req, Do_Load, Span);
                     if Do_Load then
                        Count := Types.Sample_Count (S.Srate, Span, Grid, W0);
                     end if;
                     for K in 0 .. Count - 1 loop
                        Data.Append (Sample_At
                          (S, Ch, T0 + W0 + Long_Float (K) / S.Srate, J));
                     end loop;
                     if Count = 0 then
                        C.Note := To_Unbounded_String
                          ("not loaded; pass --duration or --full");
                     end if;
                     Types.Add_Channel (Rec, C);
                     Types.Set_Samples (Rec, Rec.Channels.Last_Index, Data);
                     if Count > 0 then
                        Loaded := True;
                        W1 := Long_Float'Max (W1, W0 + Long_Float (Count) / S.Srate);
                     end if;
                  end if;
               end;
            end loop;
         end if;
      end loop;
      Rec.Window_Start := W0;
      Rec.Window_Duration := W1 - W0;

      --  Markers and irregular numeric streams become annotations.
      for S of Streams loop
         if not Is_Regular (S) then
            for K in 1 .. Natural (S.Stamps.Length) loop
               declare
                  A    : Types.Annotation;
                  Text : Unbounded_String;
               begin
                  if S.Format = F_String then
                     Text := S.Strings (K);
                  else
                     for Ch in 1 .. Natural'Min (S.Count, 8) loop
                        if Ch > 1 then
                           Append (Text, ",");
                        end if;
                        Append (Text, Types.Format_Number (S.Values (Ch) (K)));
                     end loop;
                     if S.Count > 8 then
                        Append (Text, ",...");
                     end if;
                  end if;
                  A.Onset := S.Stamps (K) - T0;
                  A.Label := To_Unbounded_String (Clip (To_String (Text), 40));
                  A.Channel := S.Display;
                  A.Description := To_Unbounded_String
                    (To_String (S.Display) & ": " & Clip (To_String (Text), 400));
                  Rec.Annotations_In_File := Rec.Annotations_In_File + 1;
                  if not Loaded or else (A.Onset >= W0 and then A.Onset <= W1) then
                     Rec.Annotations.Append (A);
                  end if;
               end;
            end loop;
         end if;
      end loop;
      declare
         function Earlier (L, R : Types.Annotation) return Boolean is (L.Onset < R.Onset);
         package By_Onset is new Types.Annotation_Vectors.Generic_Sorting (Earlier);
      begin
         By_Onset.Sort (Rec.Annotations);
      end;
   end Finish;

   procedure Read
     (Path : String;
      Req  : Types.Read_Request;
      Rec  : out Types.Recording;
      Opts : Options := (others => <>))
   is
      F       : Stream_IO.File_Type;
      Streams : Stream_Vectors.Vector;
      Buf     : Bytes_Access := new Stream_Element_Array (1 .. 65_536);
      File_Header : Unbounded_String;
      Chunks  : Natural := 0;
      Short   : Boolean := False;

      function Find (Id : Unsigned_32) return Natural is
      begin
         for I in Streams.First_Index .. Streams.Last_Index loop
            if Streams (I).Id = Id then
               return I;
            end if;
         end loop;
         return 0;
      end Find;

      procedure Read_Exact (Into : out Stream_Element_Array) is
         Last : Stream_Element_Offset;
      begin
         Stream_IO.Read (F, Into, Last);
         if Last /= Into'Last then
            raise Truncated;
         end if;
      end Read_Exact;
   begin
      Rec := (others => <>);
      begin
         Stream_IO.Open (F, Stream_IO.In_File, Path);
      exception
         when Stream_IO.Name_Error | Stream_IO.Use_Error =>
            raise Meddb.Error with "cannot open " & Path;
      end;
      declare
         Magic : Stream_Element_Array (1 .. 4);
      begin
         Read_Exact (Magic);
         if Magic /= (88, 68, 70, 58) then   --  "XDF:"
            raise Meddb.Error with Path & " is not an XDF file (no XDF: magic)";
         end if;
      exception
         when Truncated =>
            raise Meddb.Error with Path & " is not an XDF file (too short)";
      end;

      loop
         exit when Stream_IO.End_Of_File (F);
         declare
            Hdr  : Stream_Element_Array (1 .. 1);
            Lb   : Stream_Element_Array (1 .. 8);
            Nb   : Stream_Element_Offset;
            Len  : Unsigned_64 := 0;
            C    : Cursor_T;
            Tag  : Unsigned_64;
         begin
            Read_Exact (Hdr);
            Nb := Stream_Element_Offset (Hdr (1));
            if Nb /= 1 and then Nb /= 4 and then Nb /= 8 then
               raise Meddb.Error with "XDF: bad chunk length size" &
                 Stream_Element_Offset'Image (Nb) & " at chunk" & Natural'Image (Chunks + 1);
            end if;
            Read_Exact (Lb (1 .. Nb));
            for K in reverse 1 .. Nb loop
               Len := Shift_Left (Len, 8) or Unsigned_64 (Lb (K));
            end loop;
            if Len < 2 then
               raise Meddb.Error with "XDF: chunk shorter than its tag";
            end if;
            if Len > Unsigned_64 (Stream_IO.Size (F)) then
               raise Truncated;
            end if;
            if Stream_Element_Offset (Len) > Buf'Length then
               Free (Buf);
               Buf := new Stream_Element_Array (1 .. Stream_Element_Offset (Len));
            end if;
            Read_Exact (Buf (1 .. Stream_Element_Offset (Len)));
            C := (Buf => Buf, Pos => 1, Last => Stream_Element_Offset (Len));
            Tag := U64_N (C, 2);
            Chunks := Chunks + 1;
            case Tag is
               when 1 =>
                  File_Header := To_Unbounded_String (Text_Of (C, C.Last - C.Pos + 1));
               when 2 =>
                  declare
                     S : Stream;
                  begin
                     S.Id := U32 (C);
                     if Find (S.Id) /= 0 then
                        raise Meddb.Error with "XDF: duplicate header for stream" &
                          Unsigned_32'Image (S.Id);
                     end if;
                     Parse_Header (Text_Of (C, C.Last - C.Pos + 1), S);
                     Streams.Append (S);
                  end;
               when 3 =>
                  declare
                     I : constant Natural := Find (U32 (C));
                  begin
                     if I = 0 then
                        raise Meddb.Error with "XDF: samples for a stream with no header";
                     end if;
                     Read_Samples (C, Streams (I));
                  end;
               when 4 =>
                  declare
                     I : constant Natural := Find (U32 (C));
                     T : constant Long_Float := F64 (C);
                     V : constant Long_Float := F64 (C);
                  begin
                     if I /= 0 then
                        Streams (I).Clock_Times.Append (T);
                        Streams (I).Clock_Values.Append (V);
                     end if;
                  end;
               when 6 =>
                  declare
                     I : constant Natural := Find (U32 (C));
                  begin
                     if I /= 0 then
                        Streams (I).Has_Footer := True;
                     end if;
                  end;
               when others =>
                  null;   --  Boundary (5) and unknown tags
            end case;
         end;
      end loop;
      Stream_IO.Close (F);
      Free (Buf);
      Finish (Path, Req, Streams, To_String (File_Header), Chunks, Short, Opts, Rec);
   exception
      when Truncated =>
         --  A recording cut off mid-chunk (e.g. LabRecorder crashed): keep
         --  everything read so far, like pyxdf.
         if Stream_IO.Is_Open (F) then
            Stream_IO.Close (F);
         end if;
         Free (Buf);
         Short := True;
         Finish (Path, Req, Streams, To_String (File_Header), Chunks, Short, Opts, Rec);
      when others =>
         if Stream_IO.Is_Open (F) then
            Stream_IO.Close (F);
         end if;
         Free (Buf);
         raise;
   end Read;

end Meddb.Xdf;
