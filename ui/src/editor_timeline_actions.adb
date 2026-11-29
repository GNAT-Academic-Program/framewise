
with Ada.Characters.Latin_1;
with Ada.Real_Time;
with Adi.Core; use Adi.Core;
with Adi.CSS_Styles; use Adi.CSS_Styles;
with Adi.Widget_Styles; use Adi.Widget_Styles;
with Adi.Window; use Adi.Window;
with Framewise;
with Timeline_View;
with Editor_Styles; use Editor_Styles;
with Editor_Dialogs; use Editor_Dialogs;
with Editor_Controller; use Editor_Controller;

with Ada.Unchecked_Deallocation;
with Interfaces.C;
with System;
with System.Storage_Elements;

with Adi.Image;
with Adi.SDL;
with Adi.SDL.Mouse;
with Adi.SDL.Video;
with Adi.SDL.Pixelformat;
with Adi.SDL.Surface;

with Framewise.Decode;
with Timeline_Thumbnails;

package body Editor_Timeline_Actions is
   use type Buttons.Button_Handle;
   use type Labels.Label_Handle;
   use type Inputs.Text_Input_Handle;
   use type Combos.Combo_Box_Handle;
   use type Timeline_View.Views.Handle;
   use type US.Unbounded_String;
   use type Framewise.Time;
   use type Adi.SDL.Surface.SDL_Surface_Ptr;
   use type Adi.SDL.Mouse.SDL_MouseButtonFlags;
   use type Adi.SDL.Video.SDL_Window_Ptr;
   use type System.Address;
   use all type FS.Media_Kind;
   use type Ada.Real_Time.Time;
   use System.Storage_Elements;

   package Mouse renames Adi.SDL.Mouse;

   Clip_Menu_Target : US.Unbounded_String;

   --  Video playback uses actual elapsed time.
   Play_Active : Boolean := False;
   Play_Epoch : Ada.Real_Time.Time := Ada.Real_Time.Clock;
   Play_Begin : Framewise.Time := 0;
   Updating_From_Playback : Boolean := False;

   --  Holding the rewind/fast-forward controls scans continuously.
   --  A quick click moves one second; a hold scans at 2x speed.
   Scan_Direction : Integer range -1 .. 1 := 0;
   Scan_Epoch : Ada.Real_Time.Time := Ada.Real_Time.Clock;
   Scan_Begin : Framewise.Time := 0;
   Scan_Was_Held : Boolean := False;
   Previous_Left_Down : Boolean := False;

   Scan_Hold_Delay : constant Long_Float := 0.20;
   Scan_Speed : constant Long_Float := 2.0;

   function Timeline_End return Framewise.Time is
      Seq : constant FS.Sequence_View := Read_Sequence;
      Last : Framewise.Time := 0;
   begin
      for Track of Seq.Tracks loop
         if Track.Used then
            for I in 1 .. Track.Count loop
               Last := Framewise.Time'Max
                 (Last, Track.Clips (I).Start +
                  Track.Clips (I).Src_Out - Track.Clips (I).Src_In);
            end loop;
         end if;
      end loop;
      return Last;
   end Timeline_End;

   procedure Pause_Playback is
   begin
      Play_Active := False;
      Set_Selected (+Play_Button, False);
      Buttons.Set_Icon
        (Play_Button, Adi.Image.To_Handle (Play_Icon));
   end Pause_Playback;

   --  Keep the playhead inside the visible timeline without changing zoom.
   --  Leave a small margin near the edges so movement remains visible.
   procedure Reveal_Position
     (Position : Framewise.Time;
      First_Second : in out Long_Float;
      Zoom : Long_Float)
   is
      Span : constant Long_Float := Long_Float'Max
        (1.0,
         Long_Float (Get_Geometry (+Tracks).Width - 110.0) / Zoom);
      Margin : constant Long_Float :=
        Long_Float'Min (1.0, Span * 0.15);
      Seconds : constant Long_Float := Framewise.Seconds (Position);
   begin
      if Seconds < First_Second + Margin then
         First_Second := Long_Float'Max (0.0, Seconds - Margin);
      elsif Seconds > First_Second + Span - Margin then
         First_Second :=
           Long_Float'Max (0.0, Seconds - Span + Margin);
      end if;
   end Reveal_Position;

   --  One-second jump for an ordinary click on the scan buttons.
   procedure Scan_Click (Forward : Boolean) is
      V : Timeline_View.Views.Ref := Timeline_View.Views.Borrow (Tracks);
      Last : constant Framewise.Time := Timeline_End;
      Jump : constant Framewise.Time := Framewise.Time (Framewise.Timebase);
      Target : Framewise.Time := V.Playhead;
   begin
      Pause_Playback;

      if Last = 0 then
         Tell ("Add a clip to the timeline before seeking.");
         return;
      end if;

      if Forward then
         if V.Playhead >= Last - 1
           or else Jump >= Last - 1 - V.Playhead
         then
            Target := Last - 1;
         else
            Target := V.Playhead + Jump;
         end if;
      elsif V.Playhead <= Jump then
         Target := 0;
      else
         Target := V.Playhead - Jump;
      end if;

      Reveal_Position (Target, V.First_Second, V.Zoom);
      Timeline_View.Set_Playhead (V.Ptr.all, Target);
   end Scan_Click;

   procedure Begin_Scan (Direction : Integer) is
      V : Timeline_View.Views.Ref := Timeline_View.Views.Borrow (Tracks);
   begin
      Pause_Playback;
      Scan_Direction := Direction;
      Scan_Begin := V.Playhead;
      Scan_Epoch := Ada.Real_Time.Clock;
      Scan_Was_Held := False;
   end Begin_Scan;

   procedure Advance_Scan is
   begin
      if Scan_Direction = 0 then
         return;
      end if;

      declare
         Elapsed : constant Long_Float := Long_Float
           (Ada.Real_Time.To_Duration
              (Ada.Real_Time.Clock - Scan_Epoch));
      begin
         if Elapsed < Scan_Hold_Delay then
            return;
         end if;

         Scan_Was_Held := True;

         declare
            V : Timeline_View.Views.Ref :=
              Timeline_View.Views.Borrow (Tracks);
            Last : constant Framewise.Time := Timeline_End;
            Max_Seconds : constant Long_Float :=
              (if Last > 0 then Framewise.Seconds (Last - 1)
               else 0.0);
            Seconds : constant Long_Float :=
              Framewise.Seconds (Scan_Begin) +
              Long_Float (Scan_Direction) *
                (Elapsed - Scan_Hold_Delay) * Scan_Speed;
            Target_Seconds : constant Long_Float :=
              Long_Float'Max
                (0.0, Long_Float'Min (Max_Seconds, Seconds));
            Target : constant Framewise.Time := Framewise.Time
              (Target_Seconds * Long_Float (Framewise.Timebase));
         begin
            if Last = 0 then
               Scan_Direction := 0;
               return;
            end if;

            if Target /= V.Playhead then
               Reveal_Position (Target, V.First_Second, V.Zoom);
               Timeline_View.Set_Playhead (V.Ptr.all, Target);
            end if;
         end;
      end;
   end Advance_Scan;

   --  Detect initial presses and sustained holds using SDL mouse state.
   --  This avoids requiring a separate timer or repeatedly firing Clicked.
   procedure Poll_Scan is
      X, Y : aliased Float := 0.0;
      State : Mouse.SDL_MouseButtonFlags;
      Left_Down : Boolean;
   begin
      if Mouse.SDL_GetMouseFocus /= Get_SDL_Window (W) then
         Scan_Direction := 0;
         Scan_Was_Held := False;
         Previous_Left_Down := False;
         return;
      end if;

      State := Mouse.SDL_GetMouseState (X'Access, Y'Access);
      Left_Down := (State and 1) /= 0;

      if Left_Down and then not Previous_Left_Down then
         --  A new press resets any suppression left by a previous hold.
         Scan_Direction := 0;
         Scan_Was_Held := False;

         if Has_State (+Step_Back_Button, State_Hovered) then
            Begin_Scan (-1);
         elsif Has_State (+Step_Forward_Button, State_Hovered) then
            Begin_Scan (1);
         end if;

      elsif Left_Down then
         Advance_Scan;

      else
         --  Preserve Scan_Was_Held briefly so the corresponding
         --  Clicked callback does not add a one-second jump on release.
         Scan_Direction := 0;
      end if;

      Previous_Left_Down := Left_Down;
   end Poll_Scan;

   procedure Snap_Interval_Changed (Input : Widget_Handle; Text : String) is
      pragma Unreferenced (Input);
      Interval : Framewise.Time := 0;
      Valid : Boolean;
   begin
      declare
         Seconds : Long_Float;
      begin
         Seconds := Long_Float'Value (Text);
         if Seconds in 1.0 / Long_Float (Framewise.Timebase) ..
           Framewise.Seconds (Framewise.Time'Last / 2)
         then
            Interval := Framewise.Time
              (Seconds * Long_Float (Framewise.Timebase));
         end if;
      exception
         when Constraint_Error => null;
      end;

      Valid := Interval in 1 .. Framewise.Time'Last / 2;

      if Valid then
         declare
            V : Timeline_View.Views.Ref :=
              Timeline_View.Views.Borrow (Tracks);
         begin
            V.Snap_Interval := Interval;
            Mark_Dirty (+Tracks);
         end;
         Tell ("Control-drag snap interval: " &
           FS.Image_Time (Interval) & " s.");
      else
         Tell ("Enter positive snap seconds (minimum 1/90000 s); the last valid interval is still active.");
      end if;

      declare
         Text_Color : constant Color_Value :=
           (if Valid then RGB (215, 225, 239)
            else RGB (255, 150, 150));
      begin
         Set_Part_Style (+Snap_Interval_Input, Text_Part, Style.Base
           ((Text_Style with delta Color => Set (Text_Color))).Build);
      end;
   end Snap_Interval_Changed;

   procedure Cursor_Time_Changed
     (Input : Widget_Handle; Text : String)
   is
      pragma Unreferenced (Input);
      Value : Long_Float;
      Valid : Boolean := False;
   begin
      if Get_Focus_Handle (W) /=
        Widget_Handle'(+Cursor_Time_Input)
      then
         return;
      end if;

      begin
         Value := Long_Float'Value (Text);
         Valid :=
           Value in 0.0 .. Framewise.Seconds (Framewise.Time'Last / 2);
      exception
         when Constraint_Error => null;
      end;

      Set_Part_Style (+Cursor_Time_Input, Main_Part, Style.Base
        ((Width => Set (Size (Px (110.0))),
          Flex_Shrink => Set (0.0),
          Background_Color => Set_Bg
            ((if Valid then RGB (38, 50, 67)
              else RGB (91, 39, 45))),
          Padding => Set (CSS_Box (Px (6.0))),
          others => <>)).Build);

      if Valid then
         declare
            V : Timeline_View.Views.Ref :=
              Timeline_View.Views.Borrow (Tracks);
            Span : constant Long_Float := Long_Float'Max
              (1.0,
               Long_Float
                 (Get_Geometry (+Tracks).Width - 110.0) / V.Zoom);
         begin
            if Value < V.First_Second
              or else Value > V.First_Second + Span
            then
               V.First_Second :=
                 Long_Float'Max (0.0, Value - Span / 2.0);
            end if;

            Timeline_View.Set_Playhead
              (V.Ptr.all,
               Framewise.Time
                 (Value * Long_Float (Framewise.Timebase)));
         end;
      end if;
   end Cursor_Time_Changed;

   Preview_Decoder : Framewise.Decode.Handle;
   Active_Proxy : US.Unbounded_String;
   Rendered_Width, Rendered_Height : Natural := 0;
   Pending_Preview : Boolean := False;
   Pending_Text : US.Unbounded_String;
   Last_Preview : Ada.Real_Time.Time := Ada.Real_Time.Clock;

   procedure Release_Preview is
   begin
      Pause_Playback;
      Scan_Direction := 0;
      Scan_Was_Held := False;
      Framewise.Decode.Close (Preview_Decoder);
      Active_Proxy := US.Null_Unbounded_String;
      Pending_Preview := False;
   end Release_Preview;

   procedure Render_Preview (Text : String);

   procedure Show_Preview (Text : String) is
      V : Timeline_View.Views.Ref :=
        Timeline_View.Views.Borrow (Tracks);
   begin
      --  Manual seeking during playback changes the clock origin.
      if Play_Active and then not Updating_From_Playback then
         Play_Begin := V.Playhead;
         Play_Epoch := Ada.Real_Time.Clock;
      end if;

      if Get_Focus_Handle (W) /=
        Widget_Handle'(+Cursor_Time_Input)
      then
         Inputs.Set_Text
           (Cursor_Time_Input, FS.Image_Time (V.Playhead));
      end if;

      Pending_Text := US.To_Unbounded_String (Text);
      Pending_Preview := True;

      --  Normal navigation renders immediately. Continuous playback
      --  and scanning queue previews to avoid excessive decoding.
      if not V.Scrubbing
        and then not Play_Active
        and then not Scan_Was_Held
      then
         Pending_Preview := False;
         Render_Preview (Text);
         Last_Preview := Ada.Real_Time.Clock;
      end if;
   end Show_Preview;

   procedure Toggle_Playback is
      V : Timeline_View.Views.Ref :=
        Timeline_View.Views.Borrow (Tracks);
      Last : constant Framewise.Time := Timeline_End;
   begin
      if Play_Active then
         Pause_Playback;
         Tell ("Playback paused.");

      elsif Last = 0 then
         Tell ("Add a clip to the timeline before playing.");

      else
         --  Restart at zero even when automatic playback previously
         --  stopped on the last visible frame.
         if V.Playhead >= Last - 1 then
            V.First_Second := 0.0;
            Timeline_View.Set_Playhead (V.Ptr.all, 0);
         else
            Reveal_Position
              (V.Playhead, V.First_Second, V.Zoom);
         end if;

         Play_Begin := V.Playhead;
         Play_Epoch := Ada.Real_Time.Clock;
         Play_Active := True;
         Set_Selected (+Play_Button, True);
         Buttons.Set_Icon
           (Play_Button, Adi.Image.To_Handle (Pause_Icon));
         Tell ("Playing video preview (no audio).");
      end if;
   end Toggle_Playback;

   procedure Advance_Playback is
   begin
      if not Play_Active then
         return;
      end if;

      declare
         V : Timeline_View.Views.Ref :=
           Timeline_View.Views.Borrow (Tracks);
         Last : constant Framewise.Time := Timeline_End;
         Elapsed : constant Long_Float := Long_Float
           (Ada.Real_Time.To_Duration
              (Ada.Real_Time.Clock - Play_Epoch));
         Target_Seconds : constant Long_Float :=
           Framewise.Seconds (Play_Begin) + Elapsed;
      begin
         if V.Scrubbing or else V.Drag_Active or else Last = 0 then
            Pause_Playback;
            return;
         end if;

         if Target_Seconds >= Framewise.Seconds (Last) then
            Pause_Playback;
            Reveal_Position (Last - 1, V.First_Second, V.Zoom);
            Timeline_View.Set_Playhead (V.Ptr.all, Last - 1);
            Tell ("Playback finished.");
         else
            declare
               Target : constant Framewise.Time := Framewise.Time
                 (Target_Seconds * Long_Float (Framewise.Timebase));
            begin
               if Target /= V.Playhead then
                  Updating_From_Playback := True;
                  Reveal_Position
                    (Target, V.First_Second, V.Zoom);
                  Timeline_View.Set_Playhead (V.Ptr.all, Target);
                  Updating_From_Playback := False;
               end if;
            end;
         end if;
      end;
   end Advance_Playback;

   procedure Poll_Preview (Win : Window_Handle) is
      pragma Unreferenced (Win);
      Area : constant Rectangle := Get_Geometry (+Preview);
      Width : constant Positive := Positive
        (Integer'Max
           (1, Integer (Pixel_Type'Floor (Area.Width))));
      Height : constant Positive := Positive
        (Integer'Max
           (1, Integer (Pixel_Type'Floor (Area.Height))));
   begin
      Poll_Scan;
      Advance_Playback;

      -- Decode at most one thumbnail per frame and defer while editing.
      declare
         V : Timeline_View.Views.Ref := Timeline_View.Views.Borrow (Tracks);
      begin
         if not V.Scrubbing and then not V.Drag_Active and then
           Timeline_Thumbnails.Process_One
         then
            Mark_Dirty (+Tracks);
         end if;
      end;

   -- Panel/window resizing changes the canvas even if the playhead is still.
   if Width /= Rendered_Width or else Height /= Rendered_Height then
         declare
            V : Timeline_View.Views.Ref :=
              Timeline_View.Views.Borrow (Tracks);
         begin
            Pending_Text := US.To_Unbounded_String
              (Timeline_View.Preview_Text
                 (Read_Sequence, V.Playhead));
            Pending_Preview := True;
         end;
      end if;

      if Pending_Preview and then
        Ada.Real_Time.Clock >= Last_Preview +
          Ada.Real_Time.Milliseconds
            (if Play_Active or Scan_Was_Held then 33 else 80)
      then
         Pending_Preview := False;
         Render_Preview (US.To_String (Pending_Text));
         Last_Preview := Ada.Real_Time.Clock;
      end if;
   end Poll_Preview;

   procedure Render_Preview (Text : String) is
      type Pixel_Buffer_Access is access Framewise.Decode.RGBA_Buffer;

      procedure Free is new Ada.Unchecked_Deallocation
        (Framewise.Decode.RGBA_Buffer, Pixel_Buffer_Access);

      function C_Memcpy
        (Destination : System.Address;
         Source      : System.Address;
         Count       : Interfaces.C.size_t) return System.Address
      with Import        => True,
           Convention    => C,
           External_Name => "memcpy";

      Seq : constant FS.Sequence_View := Read_Sequence;
      V   : Timeline_View.Views.Ref :=
        Timeline_View.Views.Borrow (Tracks);

      Area : constant Rectangle := Get_Geometry (+Preview);
      Preview_Width : constant Positive :=
        Positive
          (Integer'Max
             (1, Integer (Pixel_Type'Floor (Area.Width))));
      Preview_Height : constant Positive :=
        Positive
          (Integer'Max
             (1, Integer (Pixel_Type'Floor (Area.Height))));
      Found : Boolean := False;
   begin
      Rendered_Width := Preview_Width;
      Rendered_Height := Preview_Height;

      if Get_Focus_Handle (W) /=
        Widget_Handle'(+Cursor_Time_Input)
      then
         Inputs.Set_Text
           (Cursor_Time_Input, FS.Image_Time (V.Playhead));
      end if;

      --  Find the video clip underneath the playhead.
      for Track of Seq.Tracks loop
         if Track.Used and then Track.Kind /= Audio then
            for I in 1 .. Track.Count loop
               declare
                  C renames Track.Clips (I);
                  Clip_End : constant Framewise.Time :=
                    C.Start + C.Src_Out - C.Src_In;
               begin
                  if V.Playhead >= C.Start
                    and then V.Playhead < Clip_End
                  then
                     Found := True;

                     declare
                        Source_Time : constant Framewise.Time :=
                          C.Src_In + (V.Playhead - C.Start);

                        Proxy_File : constant String :=
                          Framewise.Image
                            (Seq.Sources (C.Src).File) &
                          ".proxy.mov";

                        Opened : Boolean;
                        Good : Boolean;

                        Pixels : Pixel_Buffer_Access :=
                          new Framewise.Decode.RGBA_Buffer
                            (1 .. Preview_Width *
                                  Preview_Height * 4);
                     begin
                        Opened := True;

                        if US.To_String (Active_Proxy) /=
                          Proxy_File
                        then
                           Framewise.Decode.Close (Preview_Decoder);
                           Active_Proxy := US.Null_Unbounded_String;

                           Framewise.Decode.Open
                             (Preview_Decoder, Proxy_File, Opened);

                           if Opened then
                              Active_Proxy :=
                                US.To_Unbounded_String (Proxy_File);
                           end if;
                        end if;

                        if not Opened then
                           Free (Pixels);
                           Labels.Set_Icon
                             (Preview, Adi.Image.Null_Image_Handle);
                           Labels.Set_Text
                             (Preview,
                              Text & Ada.Characters.Latin_1.LF &
                              "Cannot open proxy.");
                           return;
                        end if;

                        Framewise.Decode.Frame_At
                          (H      => Preview_Decoder,
                           T      => Source_Time,
                           Width  => Preview_Width,
                           Height => Preview_Height,
                           Pixels => Pixels.all,
                           Ok     => Good,
                           Preserve_Aspect => True);

                        if not Good then
                           Free (Pixels);
                           Labels.Set_Icon
                             (Preview, Adi.Image.Null_Image_Handle);
                           Labels.Set_Text
                             (Preview,
                              Text & Ada.Characters.Latin_1.LF &
                              "Cannot decode frame.");
                           return;
                        end if;

                        declare
                           Surface :
                             Adi.SDL.Surface.SDL_Surface_Ptr :=
                               Adi.SDL.Surface.SDL_CreateSurface
                                 (Interfaces.C.int (Preview_Width),
                                  Interfaces.C.int (Preview_Height),
                                  Adi.SDL.Pixelformat.SDL_PIXELFORMAT_RGBA32);
                        begin
                           if Surface = null then
                              Free (Pixels);
                              Labels.Set_Text
                                (Preview,
                                 "Cannot create preview surface.");
                              return;
                           end if;

                           for Y in 0 .. Preview_Height - 1 loop
                              declare
                                 Result : constant System.Address :=
                                   C_Memcpy
                                     (Surface.pixels +
                                        System.Storage_Elements.Storage_Offset
                                          (Y * Natural (Surface.pitch)),
                                      Pixels
                                        (Pixels'First +
                                         Y * Preview_Width * 4)'Address,
                                      Interfaces.C.size_t
                                        (Preview_Width * 4));
                              begin
                                 if Result = System.Null_Address then
                                    Adi.SDL.Surface.SDL_DestroySurface
                                      (Surface);
                                    Free (Pixels);
                                    Labels.Set_Text
                                      (Preview,
                                       "Cannot copy preview pixels.");
                                    return;
                                 end if;
                              end;
                           end loop;

                           Free (Pixels);
                           Adi.Image.Release (Preview_Image);

                           Preview_Image :=
                             Adi.Image.Create_From_Surface (Surface);

                           if not Adi.Image.Is_Owned (Preview_Image) then
                              Adi.SDL.Surface.SDL_DestroySurface
                                (Surface);
                              Labels.Set_Text
                                (Preview,
                                 "Cannot create preview image.");
                              return;
                           end if;

                           Labels.Set_Text (Preview, "");
                           Labels.Set_Icon
                             (Preview,
                              Adi.Image.To_Handle (Preview_Image));
                           return;
                        end;
                     exception
                        when others =>
                           Release_Preview;
                           Free (Pixels);
                           Labels.Set_Icon
                             (Preview, Adi.Image.Null_Image_Handle);
                           Labels.Set_Text
                             (Preview, "Preview decode failed.");
                           return;
                     end;
                  end if;
               end;
            end loop;
         end if;
      end loop;

      if not Found then
         Labels.Set_Icon
           (Preview, Adi.Image.Null_Image_Handle);
         Adi.Image.Release (Preview_Image);
         Labels.Set_Text (Preview, Text);
      end if;
   end Render_Preview;

   procedure Reset_View is
      V : Timeline_View.Views.Ref :=
        Timeline_View.Views.Borrow (Tracks);
   begin
      Release_Preview;
      Timeline_Thumbnails.Clear;
      Current_Filter := All_Media;
      Update_Filter_Buttons;
      V.Selected_Clip := US.Null_Unbounded_String;
      V.Playhead := 0;
      V.First_Second := 0.0;
      V.Razor_Mode := False;
      Set_Selected (+Razor_Button, False);
      V.Standard_Left_Trim := True;
      Set_Selected (+Trim_Mode_Button, False);
      Timeline_View.Set_Razor_Pointer
        (V.Ptr.all, 0.0, 0.0, False);
      V.Drag_Active := False;
      V.Scrubbing := False;
      Labels.Set_Text (Tool_Status, "");
      Set_Visible (+Tool_Status, False);
   end Reset_View;

   procedure Clip_Selected (Name : String) is
   begin
      Set_Focus (W, +Tracks);
      Tell
        ((if Name'Length = 0 then
            "No clip selected."
          else
            "Selected: " & Name &
            ". Drag to move, drag an edge to trim, or use Move / Delete."));
   end Clip_Selected;

   procedure Delete_Selected is
      Name : US.Unbounded_String;
   begin
      declare
         V : Timeline_View.Views.Ref :=
           Timeline_View.Views.Borrow (Tracks);
      begin
         Name := V.Selected_Clip;
      end;

      if US.Length (Name) = 0 then
         Report_Editor_Error
           ("Delete Clip", "Select a timeline clip first.");
         return;
      end if;

      Execute_Line ("delete " & US.To_String (Name));
   end Delete_Selected;

   procedure Show_Clip_Menu
     (Widget : Widget_Handle; X, Y : Pixel_Type)
   is
      V : Timeline_View.Views.Ref :=
        Timeline_View.Views.Borrow (Tracks);
      Local : constant Rectangle := Get_Geometry (Widget);
      Visible : constant Rectangle := Geometry_In_Window (Widget);
      Name : constant String := Timeline_View.Clip_At
        (V.Ptr.all, X + Local.X - Visible.X,
         Y + Local.Y - Visible.Y);
   begin
      Menus.Hide (Clip_Menu);
      Clip_Menu_Target := US.To_Unbounded_String (Name);

      if Name = "" then
         return;
      end if;

      Menus.Clear_Items (Clip_Menu);
      Menus.Add_Item (Clip_Menu, "Snap Timeline Cursor Left");
      Menus.Add_Item (Clip_Menu, "Snap Timeline Cursor Right");
      Menus.Show_At (Clip_Menu, X, Y, 250.0);
   end Show_Clip_Menu;

   procedure Clip_Menu_Selected
     (Menu : Menus.Menu_Handle; Index : Positive; Text : String)
   is
      pragma Unreferenced (Menu, Text);
      Seq : constant FS.Sequence_View := Read_Sequence;
      V : Timeline_View.Views.Ref :=
        Timeline_View.Views.Borrow (Tracks);
   begin
      for Track of Seq.Tracks loop
         if Track.Used then
            for I in 1 .. Track.Count loop
               declare
                  C renames Track.Clips (I);
               begin
                  if Framewise.Image (C.N) =
                    US.To_String (Clip_Menu_Target)
                  then
                     Timeline_View.Set_Playhead
                       (V.Ptr.all,
                        C.Start +
                        (if Index = 2 then
                           C.Src_Out - C.Src_In
                         else 0));
                     return;
                  end if;
               end;
            end loop;
         end if;
      end loop;
   end Clip_Menu_Selected;

   procedure Clicked (Button : Widget_Handle) is
   begin
      if Button = Widget_Handle'(+Play_Button) then
         Toggle_Playback;
         return;

      elsif Button = Widget_Handle'(+Step_Back_Button) then
         if Scan_Was_Held then
            Scan_Was_Held := False;
         else
            Scan_Click (False);
         end if;
         return;

      elsif Button = Widget_Handle'(+Step_Forward_Button) then
         if Scan_Was_Held then
            Scan_Was_Held := False;
         else
            Scan_Click (True);
         end if;
         return;

      elsif Button = Widget_Handle'(+Undo_Button) then
         Execute_Line ("undo");

      elsif Button = Widget_Handle'(+Delete_Button) then
         Delete_Selected;

      elsif Button = Widget_Handle'(+Add_Track_Button) then
         Form_Target := US.To_Unbounded_String
           (Unique_Name ("track"));
         Prepare_Form
           (Add_Track, "Add Track - name and media type");
         Set_Field
           (1, "Track name (letters, numbers, underscores)",
            US.To_String (Form_Target));
         Dialogs.Show (Form);
         Set_Focus (W, +Values (1));

      elsif Button = Widget_Handle'(+Place_Button) then
         if Combos.Get_Selected_Index (Source_Choice) = 0
           or else Combos.Get_Selected_Index (Track_Choice) = 0
         then
            Report_Editor_Error
              ("Add Selected Media to Track",
               "Import a media file and add a track before adding a clip.");
            return;
         end if;

         Form_Target := US.To_Unbounded_String
           (Unique_Name ("clip"));
         Prepare_Form
           (Place_Clip, "Add selected media to selected track");
         Set_Field (1, "Source in (seconds)", "0");

         for S of FS.Sequence_Of (Editor).Sources loop
            if S.Used and then
              Framewise.Image (S.N) =
                Combos.Get_Selected_Text (Source_Choice)
            then
               Set_Field
                 (2, "Source out (seconds)",
                  FS.Image_Time (S.Length));
            end if;
         end loop;

         declare
            V : Timeline_View.Views.Ref :=
              Timeline_View.Views.Borrow (Tracks);
         begin
            Set_Field
              (3, "Timeline start (seconds)",
               FS.Image_Time (V.Playhead));
         end;

         Dialogs.Show (Form);

      elsif Button = Widget_Handle'(+Move_Button) then
         declare
            V : Timeline_View.Views.Ref :=
              Timeline_View.Views.Borrow (Tracks);
         begin
            Form_Target := V.Selected_Clip;
         end;

         for T of FS.Sequence_Of (Editor).Tracks loop
            for I in 1 .. T.Count loop
               if T.Used and then
                 Framewise.Image (T.Clips (I).N) =
                   US.To_String (Form_Target)
               then
                  Prepare_Form (Move_Clip, "Move selected clip");
                  Set_Field
                    (1, "Timeline start (seconds)",
                     FS.Image_Time (T.Clips (I).Start));
                  Dialogs.Show (Form);
                  return;
               end if;
            end loop;
         end loop;

         Report_Editor_Error
           ("Move Clip", "Select a timeline clip first.");

      else
         declare
            V : Timeline_View.Views.Ref :=
              Timeline_View.Views.Borrow (Tracks);
         begin
            if Button = Widget_Handle'(+Razor_Button) then
               V.Razor_Mode := not V.Razor_Mode;
               Set_Selected (+Razor_Button, V.Razor_Mode);
               Mark_Dirty (+Tracks);
               Labels.Set_Text
                 (Tool_Status,
                  (if V.Razor_Mode then
                     "Razor: click inside a clip to split"
                   else ""));
               Set_Visible (+Tool_Status, V.Razor_Mode);

            elsif Button = Widget_Handle'(+Trim_Mode_Button) then
               V.Standard_Left_Trim := not V.Standard_Left_Trim;
               Set_Selected
                 (+Trim_Mode_Button, not V.Standard_Left_Trim);
               Tell
                 ((if V.Standard_Left_Trim then
                     "Left trim: Standard (right edge stays fixed)."
                   else
                     "Left trim: In Place (clip returns to its original start)."));

            elsif Button = Widget_Handle'(+Zoom_In) then
               V.Zoom := Long_Float'Min (256.0, V.Zoom * 2.0);

            elsif Button = Widget_Handle'(+Zoom_Out) then
               V.Zoom := Long_Float'Max (8.0, V.Zoom / 2.0);

            elsif Button = Widget_Handle'(+Scroll_Left) then
               V.First_Second :=
                 Long_Float'Max (0.0, V.First_Second - 5.0);

            elsif Button = Widget_Handle'(+Scroll_Right) then
               V.First_Second := Long_Float'Min
                 (Framewise.Seconds (Framewise.Time'Last / 2),
                  V.First_Second + 5.0);

            elsif Button = Widget_Handle'(+Start_Button) then
               --  Return the cursor and viewport to zero.
               --  Keep the current zoom unchanged.
               V.First_Second := 0.0;
               Timeline_View.Set_Playhead (V.Ptr.all, 0);

            elsif Button = Widget_Handle'(+End_Button) then
               --  Scroll just far enough to reveal the project end.
               --  Do not change timeline zoom.
               declare
                  Last : constant Framewise.Time := Timeline_End;
               begin
                  Reveal_Position
                    (Last, V.First_Second, V.Zoom);
                  Timeline_View.Set_Playhead (V.Ptr.all, Last);
               end;
            end if;

            Mark_Dirty (+Tracks);
         end;
      end if;
   end Clicked;

end Editor_Timeline_Actions;
