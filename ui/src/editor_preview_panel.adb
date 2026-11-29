
with Adi.Core; use Adi.Core;
with Adi.CSS_Styles; use Adi.CSS_Styles;
with Adi.Widget; use Adi.Widget;
with Adi.Widget_Styles; use Adi.Widget_Styles;
with Editor_Context; use Editor_Context;
with Editor_Styles; use Editor_Styles;
with Editor_Widgets; use Editor_Widgets;
with Adi.Image;
with Adi.Widget.Extension;

package body Editor_Preview_Panel is
   use type Buttons.Button_Handle;
   use type Labels.Label_Handle;
   use type Boxes.Box_Handle;

   --  A preview is scalable canvas content, not an intrinsic-size label icon.
   --  Keep the label interface for status text while drawing the image over
   --  the allocated geometry directly, without growing the panel's minimum.
   type Preview_Canvas is new Labels.Label_Widget with null record;

   overriding procedure Layout
     (Canvas : in out Preview_Canvas) is null;

   overriding procedure Build_Items
     (Canvas : in out Preview_Canvas);

   overriding function Measure_Content
     (Canvas : Preview_Canvas) return Size_2D is ((0.0, 0.0));

   overriding function Measure_Content_At_Width
     (Canvas : Preview_Canvas;
      Assigned_Width : Pixel_Type) return Size_2D is ((0.0, 0.0));

   overriding function Get_Content_Min_Size
     (Canvas : Preview_Canvas) return Size_2D is ((0.0, 0.0));

   package Canvases is new Adi.Widget.Extension (Preview_Canvas);

   overriding procedure Build_Items
     (Canvas : in out Preview_Canvas)
   is
      Area : constant Rectangle := Get_Geometry (Canvas);
   begin
      Clear_Items (Canvas);
      Add_Item (Canvas, Make_Panel (Main_Part, Area, 0));
      Add_Item (Canvas, Make_Image
        (Icon_Part, Area,
         Labels.Get_Icon (Labels.Label_Widget (Canvas)), 1));
      Add_Item (Canvas, Make_Text
        (Label_Part, Area,
         Labels.Get_Text (Labels.Label_Widget (Canvas)), 2));
   end Build_Items;

   procedure Build is
   begin
      Add_Label (+Monitor, "Video Preview");

      Preview :=
        Labels.Try_As_Label
          (Canvases.To_Widget_Handle (Canvases.New_Widget));

      Add_Child (+Monitor, +Preview);

      Set_Part_Style
        (+Preview, Label_Part, Style.Base (Text_Style).Build);

      Set_Part_Style (+Preview, Main_Part, Style.Base
        ((Flex_Grow => Set (1.0),
          Height => Set (Size (Px (0.0))),
          Min_Height => Set (Size (Px (40.0))),
          Min_Width => Set (Size (Px (0.0))),
          Justify_Content =>
            Set (Justify_Content_Value'(Center)),
          Align_Items =>
            Set (Align_Items_Value'(Center)),
          Padding => Set (CSS_Box (Px (0.0))),
          Background_Color => Set_Bg (RGB (0, 0, 0)),
          others => <>)).Build);

      Set_Part_Style (+Playback_Row, Main_Part, Style.Base
        ((Row_Style with delta
          Justify_Content =>
            Set (Justify_Content_Value'(Center)),
          Align_Items =>
            Set (Align_Items_Value'(Center)))).Build);

      Add_Child (+Monitor, +Playback_Row);

      --  Start: double left arrows with a vertical stop bar.
      Start_Icon := Adi.Image.Load_SVG_Path
        ("M2 3 H4 V17 H2 Z " &
         "M12 3 L5 10 L12 17 Z " &
         "M20 3 L13 10 L20 17 Z",
         (22.0, 20.0),
         Fill => (220, 230, 245, 255));

      --  Rewind: two left-pointing arrows.
      Step_Back_Icon := Adi.Image.Load_SVG_Path
        ("M12 3 L4 10 L12 17 Z " &
         "M20 3 L12 10 L20 17 Z",
         (22.0, 20.0),
         Fill => (220, 230, 245, 255));

      --  Play: single right-pointing arrow.
      Play_Icon := Adi.Image.Load_SVG_Path
        ("M6 3 L17 10 L6 17 Z",
         (22.0, 20.0),
         Fill => (220, 230, 245, 255));

      --  Pause: two vertical bars.
      Pause_Icon := Adi.Image.Load_SVG_Path
        ("M5 3 H9 V17 H5 Z " &
         "M13 3 H17 V17 H13 Z",
         (22.0, 20.0),
         Fill => (220, 230, 245, 255));

      --  Fast-forward: two right-pointing arrows.
      Step_Forward_Icon := Adi.Image.Load_SVG_Path
        ("M2 3 L10 10 L2 17 Z " &
         "M10 3 L18 10 L10 17 Z",
         (22.0, 20.0),
         Fill => (220, 230, 245, 255));

      --  End: double right arrows with a vertical stop bar.
      End_Icon := Adi.Image.Load_SVG_Path
        ("M2 3 L9 10 L2 17 Z " &
         "M10 3 L17 10 L10 17 Z " &
         "M18 3 H20 V17 H18 Z",
         (22.0, 20.0),
         Fill => (220, 230, 245, 255));

      Start_Button := Make_Button (+Playback_Row, "");
      Step_Back_Button := Make_Button (+Playback_Row, "");
      Play_Button := Make_Button (+Playback_Row, "");
      Step_Forward_Button := Make_Button (+Playback_Row, "");
      End_Button := Make_Button (+Playback_Row, "");

      Buttons.Set_Icon
        (Start_Button, Adi.Image.To_Handle (Start_Icon));

      Buttons.Set_Icon
        (Step_Back_Button, Adi.Image.To_Handle (Step_Back_Icon));

      Buttons.Set_Icon
        (Play_Button, Adi.Image.To_Handle (Play_Icon));

      Buttons.Set_Icon
        (Step_Forward_Button, Adi.Image.To_Handle (Step_Forward_Icon));

      Buttons.Set_Icon
        (End_Button, Adi.Image.To_Handle (End_Icon));

      declare
         Transport : constant array (1 .. 5) of Buttons.Button_Handle :=
           [Start_Button,
            Step_Back_Button,
            Play_Button,
            Step_Forward_Button,
            End_Button];
      begin
         for H of Transport loop
            Set_Part_Style (+H, Main_Part, Style.Base
              ((Display => Set (Flex),
                Flex_Direction => Set (Row),
                Justify_Content =>
                  Set (Justify_Content_Value'(Center)),
                Align_Items =>
                  Set (Align_Items_Value'(Center)),
                Width => Set (Size (Px (44.0))),
                Height => Set (Size (Px (36.0))),
                Flex_Shrink => Set (0.0),
                Background_Color => Set_Bg (RGB (38, 50, 67)),
                others => <>))
              .On_Selected
                ((Background_Color =>
                    Set_Bg (RGB (52, 112, 204)),
                  others => <>)).Build);

            Set_Part_Style (+H, Icon_Part, Style.Base
              ((Width => Set (Size (Px (22.0))),
                Height => Set (Size (Px (20.0))),
                others => <>)).Build);
         end loop;
      end;

      Set_State (+Play_Button, State_Disabled, False);
      Set_Selected (+Play_Button, False);
   end Build;

end Editor_Preview_Panel;
