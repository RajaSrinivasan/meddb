with Ada.Strings.Fixed;
with Ada.Strings.Maps;

package body Meddb.Mini_Xml is

   function Is_Space (C : Character) return Boolean is
     (C = ' ' or else C = ASCII.HT or else C = ASCII.LF or else C = ASCII.CR);

   function Decode (S : String) return String is
      Out_S : Unbounded_String;
      I     : Natural := S'First;
   begin
      while I <= S'Last loop
         if S (I) = '&' then
            declare
               Semi : constant Natural :=
                 Ada.Strings.Fixed.Index (S (I .. S'Last), ";");
            begin
               if Semi = 0 or else Semi - I > 10 then
                  Append (Out_S, '&');
                  I := I + 1;
               else
                  declare
                     Ent : constant String := S (I + 1 .. Semi - 1);
                     Code : Natural := 0;
                  begin
                     if Ent = "lt" then
                        Append (Out_S, '<');
                     elsif Ent = "gt" then
                        Append (Out_S, '>');
                     elsif Ent = "amp" then
                        Append (Out_S, '&');
                     elsif Ent = "quot" then
                        Append (Out_S, '"');
                     elsif Ent = "apos" then
                        Append (Out_S, ''');
                     elsif Ent'Length > 1 and then Ent (Ent'First) = '#' then
                        begin
                           if Ent (Ent'First + 1) in 'x' | 'X' then
                              Code := Natural'Value
                                ("16#" & Ent (Ent'First + 2 .. Ent'Last) & "#");
                           else
                              Code := Natural'Value (Ent (Ent'First + 1 .. Ent'Last));
                           end if;
                        exception
                           when Constraint_Error =>
                              Code := Character'Pos ('?');
                        end;
                        if Code in 32 .. 126 or else Code in 9 | 10 | 13 then
                           Append (Out_S, Character'Val (Code));
                        else
                           Append (Out_S, '?');
                        end if;
                     else
                        Append (Out_S, S (I .. Semi));
                     end if;
                     I := Semi + 1;
                  end;
               end if;
            end;
         else
            Append (Out_S, S (I));
            I := I + 1;
         end if;
      end loop;
      return To_String (Out_S);
   end Decode;

   procedure Parse (Text : String; Doc : out Document) is
      I       : Natural := Text'First;
      Current : Node := No_Node;

      procedure Fail (Msg : String) is
      begin
         raise Meddb.Error with "XML: " & Msg & " at offset" &
           Natural'Image (I - Text'First);
      end Fail;

      function Find (Pattern : String) return Natural is
        (Ada.Strings.Fixed.Index (Text (I .. Text'Last), Pattern));

      procedure Add_Text (S : String) is
      begin
         if Current /= No_Node then
            declare
               E : Element := Doc.Items (Positive (Current));
            begin
               Append (E.Text, S);
               Doc.Items.Replace_Element (Positive (Current), E);
            end;
         end if;
      end Add_Text;

      procedure Open (Tag : String; Empty : Boolean) is
         E   : Element;
         New_Id : Node;
      begin
         E.Name := To_Unbounded_String (Tag);
         E.Parent := Current;
         Doc.Items.Append (E);
         New_Id := Node (Doc.Items.Last_Index);
         if Current /= No_Node then
            declare
               P : Element := Doc.Items (Positive (Current));
            begin
               if P.First = No_Node then
                  P.First := New_Id;
               else
                  declare
                     L : Element := Doc.Items (Positive (P.Last));
                  begin
                     L.Next := New_Id;
                     Doc.Items.Replace_Element (Positive (P.Last), L);
                  end;
               end if;
               P.Last := New_Id;
               Doc.Items.Replace_Element (Positive (Current), P);
            end;
         elsif New_Id /= 1 then
            Fail ("more than one root element");
         end if;
         if not Empty then
            Current := New_Id;
         end if;
      end Open;
   begin
      Doc.Items.Clear;
      while I <= Text'Last loop
         if Text (I) = '<' then
            if I + 3 <= Text'Last and then Text (I .. I + 3) = "<!--" then
               declare
                  E : constant Natural := Find ("-->");
               begin
                  if E = 0 then
                     Fail ("unterminated comment");
                  end if;
                  I := E + 3;
               end;
            elsif I + 8 <= Text'Last and then Text (I .. I + 8) = "<![CDATA[" then
               declare
                  E : constant Natural := Find ("]]>");
               begin
                  if E = 0 then
                     Fail ("unterminated CDATA");
                  end if;
                  Add_Text (Text (I + 9 .. E - 1));
                  I := E + 3;
               end;
            elsif I + 1 <= Text'Last and then Text (I + 1) in '?' | '!' then
               declare
                  E : constant Natural := Find (">");
               begin
                  if E = 0 then
                     Fail ("unterminated declaration");
                  end if;
                  I := E + 1;
               end;
            else
               declare
                  E : constant Natural := Find (">");
                  Closing : constant Boolean :=
                    I + 1 <= Text'Last and then Text (I + 1) = '/';
                  First   : Natural;
                  Last    : Natural;
                  Empty   : Boolean;
               begin
                  if E = 0 then
                     Fail ("unterminated tag");
                  end if;
                  Empty := Text (E - 1) = '/' and then not Closing;
                  First := I + 1 + (if Closing then 1 else 0);
                  Last := First;
                  while Last < E and then not Is_Space (Text (Last))
                    and then Text (Last) /= '/' and then Text (Last) /= '>'
                  loop
                     Last := Last + 1;
                  end loop;
                  if Last = First then
                     Fail ("empty tag name");
                  end if;
                  if Closing then
                     if Current = No_Node
                       or else To_String (Doc.Items (Positive (Current)).Name) /=
                         Text (First .. Last - 1)
                     then
                        Fail ("mismatched </" & Text (First .. Last - 1) & ">");
                     end if;
                     Current := Doc.Items (Positive (Current)).Parent;
                  else
                     if Current = No_Node and then not Doc.Items.Is_Empty then
                        Fail ("content after the root element");
                     end if;
                     Open (Text (First .. Last - 1), Empty);
                  end if;
                  I := E + 1;
               end;
            end if;
         else
            declare
               E : Natural := Find ("<");
            begin
               if E = 0 then
                  E := Text'Last + 1;
               end if;
               Add_Text (Decode (Text (I .. E - 1)));
               I := E;
            end;
         end if;
      end loop;
      if Current /= No_Node then
         Fail ("unclosed <" & To_String (Doc.Items (Positive (Current)).Name) & ">");
      end if;
      if Doc.Items.Is_Empty then
         Fail ("no root element");
      end if;
   end Parse;

   function Root (Doc : Document) return Node is
     (if Doc.Items.Is_Empty then No_Node else 1);

   function Name (Doc : Document; N : Node) return String is
     (if N = No_Node then "" else To_String (Doc.Items (Positive (N)).Name));

   function Text (Doc : Document; N : Node) return String is
     (if N = No_Node then ""
      else Ada.Strings.Fixed.Trim
        (To_String (Doc.Items (Positive (N)).Text),
         Ada.Strings.Maps.To_Set (" " & ASCII.HT & ASCII.LF & ASCII.CR),
         Ada.Strings.Maps.To_Set (" " & ASCII.HT & ASCII.LF & ASCII.CR)));

   function Matching (Doc : Document; N : Node; Want : String) return Node is
      C : Node := N;
   begin
      while C /= No_Node loop
         if Want = "" or else To_String (Doc.Items (Positive (C)).Name) = Want then
            return C;
         end if;
         C := Doc.Items (Positive (C)).Next;
      end loop;
      return No_Node;
   end Matching;

   function First_Child (Doc : Document; N : Node; Name : String := "") return Node is
     (if N = No_Node then No_Node
      else Matching (Doc, Doc.Items (Positive (N)).First, Name));

   function Next_Sibling (Doc : Document; N : Node; Name : String := "") return Node is
     (if N = No_Node then No_Node
      else Matching (Doc, Doc.Items (Positive (N)).Next, Name));

   function Path (Doc : Document; From : Node; Path : String) return Node is
      N     : Node := From;
      Start : Natural := Path'First;
   begin
      for I in Path'First .. Path'Last + 1 loop
         if I > Path'Last or else Path (I) = '/' then
            if I > Start then
               N := First_Child (Doc, N, Path (Start .. I - 1));
               if N = No_Node then
                  return No_Node;
               end if;
            end if;
            Start := I + 1;
         end if;
      end loop;
      return N;
   end Path;

   function Path_Text (Doc : Document; From : Node; Path : String;
                       Default : String := "") return String
   is
      N : constant Node := Mini_Xml.Path (Doc, From, Path);
   begin
      if N = No_Node then
         return Default;
      end if;
      return Text (Doc, N);
   end Path_Text;

end Meddb.Mini_Xml;
