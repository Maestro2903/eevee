using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage.Streams;

namespace Eevee;

internal static class Look
{
    public static void Size(Window window, int wide, int high)
    {
        var area = Microsoft.UI.Windowing.DisplayArea.GetFromWindowId(window.AppWindow.Id, Microsoft.UI.Windowing.DisplayAreaFallback.Nearest).WorkArea;
        var zoom = Eyes.Zoom(area);
        var (w, h) = (Math.Min((int)(wide * zoom), area.Width * 94 / 100), Math.Min((int)(high * zoom), area.Height * 94 / 100));
        window.AppWindow.MoveAndResize(new Windows.Graphics.RectInt32(area.X + (area.Width - w) / 2, area.Y + (area.Height - h) / 2, w, h));
    }

    public const double Column = 808, Control = 200;
    public static Thickness Page => new(24, 20, 24, 48);

    public static ScrollViewer Scroll(FrameworkElement page)
    {
        var room = new Grid { Children = { page }, HorizontalAlignment = HorizontalAlignment.Left };
        var s = new ScrollViewer { Content = room, HorizontalScrollMode = ScrollMode.Disabled };
        page.HorizontalAlignment = HorizontalAlignment.Center;
        s.SizeChanged += (_, e) => (room.Width, page.Width) = (e.NewSize.Width, Math.Min(page.MaxWidth, Math.Max(0, e.NewSize.Width - page.Margin.Left - page.Margin.Right)));
        return s;
    }

    public static StackPanel Sheet(double gap, params UIElement?[] all) { var s = Stack(gap, all); (s.MaxWidth, s.Padding, s.Tag) = (Column, Page, "sheet"); return s; }

    public static void Empty(Panel all, params IEnumerable<FrameworkElement> keeps) { foreach (var e in keeps) Detached(e); all.Children.Clear(); }

    public static T Detached<T>(T e) where T : FrameworkElement
    {
        switch (e.Parent ?? VisualTreeHelper.GetParent(e)) { case Panel p: p.Children.Remove(e); break; case Border b: b.Child = null; break; case ContentControl c: c.Content = null; break; }
        return e;
    }

    private const string Xaml = """
        <ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
          <ResourceDictionary.ThemeDictionaries>
            <ResourceDictionary x:Key="Light">
              <SolidColorBrush x:Key="PageBrush" Color="#FEFDFF"/>
              <SolidColorBrush x:Key="PanelBrush" Color="#F6F4F8"/>
              <SolidColorBrush x:Key="InkBrush" Color="#211F26"/>
              <SolidColorBrush x:Key="QuietBrush" Color="#65636D"/>
              <SolidColorBrush x:Key="MarkerBrush" Color="#6E4FC6"/>
              <SolidColorBrush x:Key="OnMarkerBrush" Color="#FFFFFF"/>
              <SolidColorBrush x:Key="SoftBrush" Color="#266E4FC6"/>
              <SolidColorBrush x:Key="LineBrush" Color="#17211F26"/>
              <SolidColorBrush x:Key="SideBrush" Color="#59EDE9F3"/>
              <SolidColorBrush x:Key="GlassBrush" Color="#FAF9FC"/>
              <SolidColorBrush x:Key="CardBrush" Color="#F6F4F8"/>
              <SolidColorBrush x:Key="WellBrush" Color="#0D211F26"/>
              <SolidColorBrush x:Key="PetalBrush" Color="#CDB4F2"/>
              <SolidColorBrush x:Key="FillBrush" Color="#12211F26"/>
              <SolidColorBrush x:Key="FillOverBrush" Color="#1F211F26"/>
              <SolidColorBrush x:Key="FillDownBrush" Color="#2B211F26"/>
              <SolidColorBrush x:Key="ButtonBackground" Color="#12211F26"/>
              <SolidColorBrush x:Key="ButtonBackgroundPointerOver" Color="#1F211F26"/>
              <SolidColorBrush x:Key="ButtonBackgroundPressed" Color="#2B211F26"/>
              <SolidColorBrush x:Key="ButtonBackgroundDisabled" Color="#0A211F26"/>
              <SolidColorBrush x:Key="ButtonForeground" Color="#211F26"/>
              <SolidColorBrush x:Key="ButtonForegroundPointerOver" Color="#211F26"/>
              <SolidColorBrush x:Key="ButtonForegroundPressed" Color="#211F26"/>
              <SolidColorBrush x:Key="AccentButtonBackground" Color="#6E4FC6"/>
              <SolidColorBrush x:Key="AccentButtonBackgroundPointerOver" Color="#E66E4FC6"/>
              <SolidColorBrush x:Key="AccentButtonBackgroundPressed" Color="#CC6E4FC6"/>
              <SolidColorBrush x:Key="AccentButtonBackgroundDisabled" Color="#14211F26"/>
              <SolidColorBrush x:Key="AccentButtonForegroundDisabled" Color="#65636D"/>
              <SolidColorBrush x:Key="SliderTrackFill" Color="#24211F26"/>
              <SolidColorBrush x:Key="SliderTrackFillPointerOver" Color="#24211F26"/>
              <SolidColorBrush x:Key="SliderTrackFillPressed" Color="#24211F26"/>
              <SolidColorBrush x:Key="ProgressBarBackground" Color="#24211F26"/>
              <SolidColorBrush x:Key="ListViewItemBackgroundSelected" Color="#266E4FC6"/>
              <SolidColorBrush x:Key="ListViewItemBackgroundSelectedPointerOver" Color="#266E4FC6"/>
              <SolidColorBrush x:Key="ListViewItemBackgroundSelectedPressed" Color="#266E4FC6"/>
              <SolidColorBrush x:Key="ListViewItemBackgroundPointerOver" Color="#12211F26"/>
              <SolidColorBrush x:Key="AccentButtonForeground" Color="#FFFFFF"/>
              <SolidColorBrush x:Key="AccentButtonForegroundPointerOver" Color="#FFFFFF"/>
              <SolidColorBrush x:Key="AccentButtonForegroundPressed" Color="#FFFFFF"/>
              <SolidColorBrush x:Key="ComboBoxBackground" Color="#12211F26"/>
              <SolidColorBrush x:Key="ComboBoxBackgroundPointerOver" Color="#1F211F26"/>
              <SolidColorBrush x:Key="ComboBoxBackgroundPressed" Color="#1F211F26"/>
              <SolidColorBrush x:Key="TextControlBackground" Color="#FEFDFF"/>
              <SolidColorBrush x:Key="TextControlBackgroundPointerOver" Color="#FEFDFF"/>
              <SolidColorBrush x:Key="TextControlBackgroundFocused" Color="#FEFDFF"/>
              <SolidColorBrush x:Key="TextControlBorderBrush" Color="#24211F26"/>
              <SolidColorBrush x:Key="TextControlBorderBrushPointerOver" Color="#3D211F26"/>
              <SolidColorBrush x:Key="TextControlBorderBrushFocused" Color="#6E4FC6"/>
              <SolidColorBrush x:Key="TextControlForeground" Color="#211F26"/>
              <SolidColorBrush x:Key="TextControlForegroundPointerOver" Color="#211F26"/>
              <SolidColorBrush x:Key="TextControlForegroundFocused" Color="#211F26"/>
              <SolidColorBrush x:Key="TextControlPlaceholderForeground" Color="#65636D"/>
              <SolidColorBrush x:Key="TextControlPlaceholderForegroundPointerOver" Color="#65636D"/>
              <SolidColorBrush x:Key="TextControlPlaceholderForegroundFocused" Color="#65636D"/>
              <SolidColorBrush x:Key="ExpanderHeaderBackground" Color="#F6F4F8"/>
              <SolidColorBrush x:Key="ExpanderContentBackground" Color="#F6F4F8"/>
              <SolidColorBrush x:Key="ToggleSwitchStrokeOff" Color="#66211F26"/>
              <SolidColorBrush x:Key="ContentDialogBackground" Color="#FEFDFF"/>
              <SolidColorBrush x:Key="ContentDialogTopOverlay" Color="#FEFDFF"/>
              <SolidColorBrush x:Key="ContentDialogSeparatorBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ContentDialogBorderBrush" Color="#17211F26"/>
              <SolidColorBrush x:Key="ButtonBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ButtonBorderBrushPointerOver" Color="#00000000"/>
              <SolidColorBrush x:Key="ButtonBorderBrushPressed" Color="#00000000"/>
              <SolidColorBrush x:Key="ButtonBorderBrushDisabled" Color="#00000000"/>
              <SolidColorBrush x:Key="AccentButtonBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="AccentButtonBorderBrushPointerOver" Color="#00000000"/>
              <SolidColorBrush x:Key="AccentButtonBorderBrushPressed" Color="#00000000"/>
              <SolidColorBrush x:Key="AccentButtonBorderBrushDisabled" Color="#00000000"/>
              <SolidColorBrush x:Key="ComboBoxBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ComboBoxBorderBrushPointerOver" Color="#00000000"/>
              <SolidColorBrush x:Key="ComboBoxBorderBrushPressed" Color="#00000000"/>
              <SolidColorBrush x:Key="ExpanderHeaderBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ExpanderHeaderBorderPointerOverBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ExpanderHeaderBorderPressedBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ExpanderContentBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="SplitViewPaneBackground" Color="#00000000"/>
            </ResourceDictionary>
            <ResourceDictionary x:Key="Dark">
              <SolidColorBrush x:Key="PageBrush" Color="#121116"/>
              <SolidColorBrush x:Key="PanelBrush" Color="#1E1C21"/>
              <SolidColorBrush x:Key="InkBrush" Color="#EEEEF0"/>
              <SolidColorBrush x:Key="QuietBrush" Color="#B5B2BC"/>
              <SolidColorBrush x:Key="MarkerBrush" Color="#CDB4F2"/>
              <SolidColorBrush x:Key="OnMarkerBrush" Color="#1A1326"/>
              <SolidColorBrush x:Key="SoftBrush" Color="#26CDB4F2"/>
              <SolidColorBrush x:Key="LineBrush" Color="#1AEEEEF0"/>
              <SolidColorBrush x:Key="SideBrush" Color="#33231F2A"/>
              <SolidColorBrush x:Key="GlassBrush" Color="#1C1B20"/>
              <SolidColorBrush x:Key="CardBrush" Color="#1E1C21"/>
              <SolidColorBrush x:Key="WellBrush" Color="#12EEEEF0"/>
              <SolidColorBrush x:Key="PetalBrush" Color="#CDB4F2"/>
              <SolidColorBrush x:Key="FillBrush" Color="#12EEEEF0"/>
              <SolidColorBrush x:Key="FillOverBrush" Color="#1FEEEEF0"/>
              <SolidColorBrush x:Key="FillDownBrush" Color="#2BEEEEF0"/>
              <SolidColorBrush x:Key="ButtonBackground" Color="#12EEEEF0"/>
              <SolidColorBrush x:Key="ButtonBackgroundPointerOver" Color="#1FEEEEF0"/>
              <SolidColorBrush x:Key="ButtonBackgroundPressed" Color="#2BEEEEF0"/>
              <SolidColorBrush x:Key="ButtonBackgroundDisabled" Color="#0AEEEEF0"/>
              <SolidColorBrush x:Key="ButtonForeground" Color="#EEEEF0"/>
              <SolidColorBrush x:Key="ButtonForegroundPointerOver" Color="#EEEEF0"/>
              <SolidColorBrush x:Key="ButtonForegroundPressed" Color="#EEEEF0"/>
              <SolidColorBrush x:Key="AccentButtonBackground" Color="#CDB4F2"/>
              <SolidColorBrush x:Key="AccentButtonBackgroundPointerOver" Color="#E6CDB4F2"/>
              <SolidColorBrush x:Key="AccentButtonBackgroundPressed" Color="#CCCDB4F2"/>
              <SolidColorBrush x:Key="AccentButtonBackgroundDisabled" Color="#14EEEEF0"/>
              <SolidColorBrush x:Key="AccentButtonForegroundDisabled" Color="#B5B2BC"/>
              <SolidColorBrush x:Key="SliderTrackFill" Color="#24EEEEF0"/>
              <SolidColorBrush x:Key="SliderTrackFillPointerOver" Color="#24EEEEF0"/>
              <SolidColorBrush x:Key="SliderTrackFillPressed" Color="#24EEEEF0"/>
              <SolidColorBrush x:Key="ProgressBarBackground" Color="#24EEEEF0"/>
              <SolidColorBrush x:Key="ListViewItemBackgroundSelected" Color="#26CDB4F2"/>
              <SolidColorBrush x:Key="ListViewItemBackgroundSelectedPointerOver" Color="#26CDB4F2"/>
              <SolidColorBrush x:Key="ListViewItemBackgroundSelectedPressed" Color="#26CDB4F2"/>
              <SolidColorBrush x:Key="ListViewItemBackgroundPointerOver" Color="#12EEEEF0"/>
              <SolidColorBrush x:Key="AccentButtonForeground" Color="#1A1326"/>
              <SolidColorBrush x:Key="AccentButtonForegroundPointerOver" Color="#1A1326"/>
              <SolidColorBrush x:Key="AccentButtonForegroundPressed" Color="#1A1326"/>
              <SolidColorBrush x:Key="ComboBoxBackground" Color="#12EEEEF0"/>
              <SolidColorBrush x:Key="ComboBoxBackgroundPointerOver" Color="#1FEEEEF0"/>
              <SolidColorBrush x:Key="ComboBoxBackgroundPressed" Color="#1FEEEEF0"/>
              <SolidColorBrush x:Key="TextControlBackground" Color="#121116"/>
              <SolidColorBrush x:Key="TextControlBackgroundPointerOver" Color="#121116"/>
              <SolidColorBrush x:Key="TextControlBackgroundFocused" Color="#121116"/>
              <SolidColorBrush x:Key="TextControlBorderBrush" Color="#24EEEEF0"/>
              <SolidColorBrush x:Key="TextControlBorderBrushPointerOver" Color="#3DEEEEF0"/>
              <SolidColorBrush x:Key="TextControlBorderBrushFocused" Color="#CDB4F2"/>
              <SolidColorBrush x:Key="TextControlForeground" Color="#EEEEF0"/>
              <SolidColorBrush x:Key="TextControlForegroundPointerOver" Color="#EEEEF0"/>
              <SolidColorBrush x:Key="TextControlForegroundFocused" Color="#EEEEF0"/>
              <SolidColorBrush x:Key="TextControlPlaceholderForeground" Color="#B5B2BC"/>
              <SolidColorBrush x:Key="TextControlPlaceholderForegroundPointerOver" Color="#B5B2BC"/>
              <SolidColorBrush x:Key="TextControlPlaceholderForegroundFocused" Color="#B5B2BC"/>
              <SolidColorBrush x:Key="ExpanderHeaderBackground" Color="#1E1C21"/>
              <SolidColorBrush x:Key="ExpanderContentBackground" Color="#1E1C21"/>
              <SolidColorBrush x:Key="ToggleSwitchStrokeOff" Color="#66EEEEF0"/>
              <SolidColorBrush x:Key="ContentDialogBackground" Color="#121116"/>
              <SolidColorBrush x:Key="ContentDialogTopOverlay" Color="#121116"/>
              <SolidColorBrush x:Key="ContentDialogSeparatorBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ContentDialogBorderBrush" Color="#1AEEEEF0"/>
              <SolidColorBrush x:Key="ButtonBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ButtonBorderBrushPointerOver" Color="#00000000"/>
              <SolidColorBrush x:Key="ButtonBorderBrushPressed" Color="#00000000"/>
              <SolidColorBrush x:Key="ButtonBorderBrushDisabled" Color="#00000000"/>
              <SolidColorBrush x:Key="AccentButtonBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="AccentButtonBorderBrushPointerOver" Color="#00000000"/>
              <SolidColorBrush x:Key="AccentButtonBorderBrushPressed" Color="#00000000"/>
              <SolidColorBrush x:Key="AccentButtonBorderBrushDisabled" Color="#00000000"/>
              <SolidColorBrush x:Key="ComboBoxBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ComboBoxBorderBrushPointerOver" Color="#00000000"/>
              <SolidColorBrush x:Key="ComboBoxBorderBrushPressed" Color="#00000000"/>
              <SolidColorBrush x:Key="ExpanderHeaderBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ExpanderHeaderBorderPointerOverBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ExpanderHeaderBorderPressedBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="ExpanderContentBorderBrush" Color="#00000000"/>
              <SolidColorBrush x:Key="SplitViewPaneBackground" Color="#00000000"/>
            </ResourceDictionary>
            <ResourceDictionary x:Key="HighContrast">
              <SolidColorBrush x:Key="PageBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="PanelBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="InkBrush" Color="{ThemeResource SystemColorWindowTextColor}"/>
              <SolidColorBrush x:Key="QuietBrush" Color="{ThemeResource SystemColorWindowTextColor}"/>
              <SolidColorBrush x:Key="MarkerBrush" Color="{ThemeResource SystemColorHighlightColor}"/>
              <SolidColorBrush x:Key="OnMarkerBrush" Color="{ThemeResource SystemColorHighlightTextColor}"/>
              <SolidColorBrush x:Key="SoftBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="LineBrush" Color="{ThemeResource SystemColorWindowTextColor}"/>
              <SolidColorBrush x:Key="SideBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="GlassBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="CardBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="WellBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="FillBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="FillOverBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="FillDownBrush" Color="{ThemeResource SystemColorWindowColor}"/>
              <SolidColorBrush x:Key="PetalBrush" Color="#CDB4F2"/>
            </ResourceDictionary>
          </ResourceDictionary.ThemeDictionaries>
          <FontFamily x:Key="Geist">ms-appx:///Fonts/Geist.ttf#Geist</FontFamily>
          <FontFamily x:Key="ContentControlThemeFontFamily">ms-appx:///Fonts/Geist.ttf#Geist</FontFamily>
          <FontFamily x:Key="EeveeIcons">ms-appx:///Fonts/Icons.ttf#Eevee Icons</FontFamily>
          <CornerRadius x:Key="OverlayCornerRadius">14</CornerRadius>
          <CornerRadius x:Key="ListViewItemCornerRadius">10</CornerRadius>
          <x:Boolean x:Key="ListViewItemSelectionIndicatorVisualEnabled">False</x:Boolean>
          <Thickness x:Key="ExpanderHeaderBorderThickness">0</Thickness>
          <Thickness x:Key="ExpanderContentDownBorderThickness">0</Thickness>
          <x:Double x:Key="ProgressBarMinHeight">4</x:Double>
          <x:Double x:Key="ProgressBarTrackHeight">4</x:Double>
          <CornerRadius x:Key="ProgressBarCornerRadius">2</CornerRadius>
          <Thickness x:Key="TextControlBorderThemeThicknessFocused">1</Thickness>
          <Style TargetType="ComboBox" BasedOn="{StaticResource DefaultComboBoxStyle}"><Setter Property="Background" Value="{ThemeResource ComboBoxBackground}"/><Setter Property="BorderBrush" Value="{ThemeResource ComboBoxBorderBrush}"/><Setter Property="BorderThickness" Value="0"/><Setter Property="CornerRadius" Value="17"/><Setter Property="MinHeight" Value="34"/><Setter Property="Padding" Value="14,0,0,0"/></Style>
          <Style TargetType="TextBox" BasedOn="{StaticResource DefaultTextBoxStyle}"><Setter Property="CornerRadius" Value="10"/><Setter Property="MinHeight" Value="34"/><Setter Property="Padding" Value="12,7,10,7"/></Style>
          <Style TargetType="PasswordBox" BasedOn="{StaticResource DefaultPasswordBoxStyle}"><Setter Property="CornerRadius" Value="10"/><Setter Property="MinHeight" Value="34"/><Setter Property="Padding" Value="12,7,10,7"/></Style>
          <Style TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="BorderThickness" Value="0"/><Setter Property="CornerRadius" Value="17"/><Setter Property="MinHeight" Value="34"/><Setter Property="Padding" Value="15,0"/><Setter Property="FontWeight" Value="Medium"/></Style>
          <Style x:Key="Main" TargetType="Button" BasedOn="{StaticResource AccentButtonStyle}"><Setter Property="BorderThickness" Value="0"/><Setter Property="CornerRadius" Value="17"/><Setter Property="MinHeight" Value="34"/><Setter Property="Padding" Value="18,0"/><Setter Property="FontWeight" Value="Medium"/></Style>
          <Style x:Key="Round" TargetType="Button" BasedOn="{StaticResource AccentButtonStyle}"><Setter Property="BorderThickness" Value="0"/><Setter Property="CornerRadius" Value="18"/><Setter Property="Width" Value="36"/><Setter Property="Height" Value="36"/><Setter Property="Padding" Value="0"/></Style>
          <Style x:Key="Body" TargetType="TextBlock"><Setter Property="FontFamily" Value="{StaticResource Geist}"/><Setter Property="Typography.NumeralAlignment" Value="Tabular"/><Setter Property="Foreground" Value="{ThemeResource InkBrush}"/><Setter Property="FontSize" Value="14"/><Setter Property="TextWrapping" Value="Wrap"/></Style>
          <Style x:Key="Plain" TargetType="TextBlock"><Setter Property="FontFamily" Value="{StaticResource Geist}"/><Setter Property="Typography.NumeralAlignment" Value="Tabular"/><Setter Property="FontSize" Value="14"/></Style>
          <Style x:Key="Quiet" TargetType="TextBlock" BasedOn="{StaticResource Body}"><Setter Property="Foreground" Value="{ThemeResource QuietBrush}"/></Style>
          <Style x:Key="Small" TargetType="TextBlock" BasedOn="{StaticResource Quiet}"><Setter Property="FontSize" Value="13"/></Style>
          <Style x:Key="Strong" TargetType="TextBlock" BasedOn="{StaticResource Body}"><Setter Property="FontWeight" Value="SemiBold"/></Style>
          <Style x:Key="Medium" TargetType="TextBlock" BasedOn="{StaticResource Body}"><Setter Property="FontWeight" Value="Medium"/></Style>
          <Style x:Key="Wrong" TargetType="TextBlock" BasedOn="{StaticResource Body}"><Setter Property="Foreground" Value="{ThemeResource SystemFillColorCriticalBrush}"/></Style>
          <Style x:Key="Head" TargetType="TextBlock" BasedOn="{StaticResource Strong}"><Setter Property="FontSize" Value="17"/></Style>
          <Style x:Key="Title" TargetType="TextBlock" BasedOn="{StaticResource Strong}"><Setter Property="FontSize" Value="26"/><Setter Property="CharacterSpacing" Value="-20"/></Style>
          <Style x:Key="Big" TargetType="TextBlock" BasedOn="{StaticResource Strong}"><Setter Property="FontSize" Value="30"/><Setter Property="CharacterSpacing" Value="-23"/></Style>
          <Style x:Key="Card" TargetType="Border"><Setter Property="Background" Value="{ThemeResource PanelBrush}"/><Setter Property="CornerRadius" Value="16"/></Style>
          <Style x:Key="Widget" TargetType="Border"><Setter Property="Background" Value="{ThemeResource PanelBrush}"/><Setter Property="CornerRadius" Value="24"/></Style>
          <Style x:Key="Pane" TargetType="Border"><Setter Property="Background" Value="{ThemeResource GlassBrush}"/></Style>
          <Style x:Key="Part" TargetType="Border"><Setter Property="BorderBrush" Value="{ThemeResource LineBrush}"/></Style>
          <Style TargetType="TimePicker"><Setter Property="Background" Value="{ThemeResource ComboBoxBackground}"/><Setter Property="BorderBrush" Value="{ThemeResource ComboBoxBorderBrush}"/><Setter Property="BorderThickness" Value="0"/></Style>
          <Style x:Key="Glass" TargetType="Border"><Setter Property="Background" Value="{ThemeResource GlassBrush}"/><Setter Property="BorderBrush" Value="{ThemeResource LineBrush}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="24"/></Style>
          <Style x:Key="Page" TargetType="Border"><Setter Property="Background" Value="{ThemeResource PageBrush}"/></Style>
          <Style x:Key="Side" TargetType="Border"><Setter Property="Background" Value="{ThemeResource SideBrush}"/><Setter Property="BorderBrush" Value="{ThemeResource LineBrush}"/><Setter Property="BorderThickness" Value="0,0,1,0"/></Style>
          <Style x:Key="Mine" TargetType="Border"><Setter Property="Background" Value="{ThemeResource SoftBrush}"/><Setter Property="CornerRadius" Value="19"/><Setter Property="Padding" Value="16,9"/><Setter Property="HorizontalAlignment" Value="Right"/></Style>
          <Style x:Key="Well" TargetType="Border"><Setter Property="Background" Value="{ThemeResource WellBrush}"/><Setter Property="CornerRadius" Value="10"/><Setter Property="Padding" Value="12,10"/></Style>
          <Style x:Key="Chip" TargetType="Border"><Setter Property="Background" Value="{ThemeResource SoftBrush}"/><Setter Property="CornerRadius" Value="10"/></Style>
          <Style x:Key="Face" TargetType="Border"><Setter Property="Background" Value="{ThemeResource FillOverBrush}"/></Style>
          <Style x:Key="Box" TargetType="Border"><Setter Property="Background" Value="{ThemeResource PanelBrush}"/><Setter Property="BorderBrush" Value="{ThemeResource LineBrush}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="26"/><Setter Property="Padding" Value="7"/></Style>
          <Style x:Key="Gone" TargetType="Border"><Setter Property="Background" Value="{ThemeResource MarkerBrush}"/></Style>
          <Style x:Key="Ink" TargetType="Border"><Setter Property="Background" Value="{ThemeResource InkBrush}"/></Style>
          <Style x:Key="IconOn" TargetType="FontIcon"><Setter Property="Foreground" Value="{ThemeResource MarkerBrush}"/></Style>
          <Style x:Key="IconOff" TargetType="FontIcon"><Setter Property="Foreground" Value="{ThemeResource QuietBrush}"/></Style>
          <Style x:Key="IconInk" TargetType="FontIcon"><Setter Property="Foreground" Value="{ThemeResource InkBrush}"/></Style>
          <Style x:Key="Link" TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="Background" Value="Transparent"/><Setter Property="Foreground" Value="{ThemeResource QuietBrush}"/><Setter Property="BorderThickness" Value="0"/><Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="Medium"/><Setter Property="Padding" Value="9,3"/><Setter Property="MinHeight" Value="0"/><Setter Property="CornerRadius" Value="8"/></Style>
          <Style x:Key="Field" TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="BorderThickness" Value="0"/><Setter Property="Height" Value="34"/><Setter Property="Padding" Value="11,0"/><Setter Property="CornerRadius" Value="17"/><Setter Property="FontWeight" Value="Normal"/><Setter Property="HorizontalAlignment" Value="Stretch"/></Style>
          <Style x:Key="Disc" TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="BorderThickness" Value="0"/><Setter Property="Width" Value="34"/><Setter Property="Height" Value="34"/><Setter Property="Padding" Value="0"/><Setter Property="CornerRadius" Value="17"/></Style>
          <Style x:Key="Bare" TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="0"/><Setter Property="MinHeight" Value="0"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><ContentPresenter Content="{TemplateBinding Content}" Background="Transparent" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" VerticalAlignment="Center"/></ControlTemplate></Setter.Value></Setter></Style>
          <Style x:Key="Picked" TargetType="Border" BasedOn="{StaticResource Card}"><Setter Property="BorderBrush" Value="{ThemeResource MarkerBrush}"/><Setter Property="BorderThickness" Value="1.5"/></Style>
          <Style x:Key="Mark" TargetType="Border"><Setter Property="Background" Value="{ThemeResource FillBrush}"/><Setter Property="Width" Value="24"/><Setter Property="Height" Value="24"/><Setter Property="CornerRadius" Value="12"/></Style>
          <Style x:Key="MarkHere" TargetType="Border" BasedOn="{StaticResource Mark}"><Setter Property="Background" Value="{ThemeResource MarkerBrush}"/></Style>
          <Style x:Key="MarkText" TargetType="TextBlock" BasedOn="{StaticResource Strong}"><Setter Property="FontSize" Value="12"/><Setter Property="LineHeight" Value="16"/></Style>
          <Style x:Key="MarkTextHere" TargetType="TextBlock" BasedOn="{StaticResource MarkText}"><Setter Property="Foreground" Value="{ThemeResource OnMarkerBrush}"/></Style>
          <Style x:Key="Line" TargetType="Border"><Setter Property="Background" Value="{ThemeResource LineBrush}"/><Setter Property="Height" Value="1"/></Style>
          <Style x:Key="Bar" TargetType="Rectangle"><Setter Property="Fill" Value="{ThemeResource MarkerBrush}"/></Style>
          <Style x:Key="Petal" TargetType="Path" xmlns:s="using:Microsoft.UI.Xaml.Shapes"><Setter Property="Fill" Value="{ThemeResource PetalBrush}"/></Style>
          <Style x:Key="Words" TargetType="RichTextBlock"><Setter Property="FontFamily" Value="{StaticResource Geist}"/><Setter Property="Foreground" Value="{ThemeResource InkBrush}"/><Setter Property="FontSize" Value="15"/><Setter Property="LineHeight" Value="23"/><Setter Property="IsTextSelectionEnabled" Value="True"/></Style>
          <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="0"/><Setter Property="Width" Value="34"/><Setter Property="Height" Value="34"/><Setter Property="MinHeight" Value="0"/><Setter Property="CornerRadius" Value="17"/></Style>
          <Style x:Key="Row" TargetType="Button" BasedOn="{StaticResource DefaultButtonStyle}"><Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="Padding" Value="12,8"/><Setter Property="CornerRadius" Value="10"/><Setter Property="FontWeight" Value="Normal"/><Setter Property="HorizontalAlignment" Value="Stretch"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/></Style>
        </ResourceDictionary>
        """;

    private static readonly Dictionary<string, Style> Known = [];

    public static void Begin(ResourceDictionary into)
    {
        foreach (var (name, hex) in new (string, uint)[] { ("SystemAccentColor", 0xFF6E4FC6), ("SystemAccentColorLight1", 0xFF9C80DC), ("SystemAccentColorLight2", 0xFFCDB4F2), ("SystemAccentColorLight3", 0xFFE0D1F8), ("SystemAccentColorDark1", 0xFF6E4FC6), ("SystemAccentColorDark2", 0xFF5B3FAE), ("SystemAccentColorDark3", 0xFF482F90) }) into[name] = Of(hex);
        into.MergedDictionaries.Add(new XamlControlsResources());
        var all = Xaml.Replace(" xmlns:s=\"using:Microsoft.UI.Xaml.Shapes\"", "");
        try { into.MergedDictionaries.Add((ResourceDictionary)XamlReader.Load(all)); }
        catch (XamlParseException e) { throw new InvalidOperationException(string.Join("\n", Faults(all).Prepend(e.Message))); }
    }

    private static IEnumerable<string> Faults(string all)
    {
        var lines = all.Split('\n').ToList();
        for (var i = 0; i < 40; i++)
        {
            var (at, why) = (-1, "");
            try { XamlReader.Load(string.Join('\n', lines)); } catch (XamlParseException e) { why = e.Message; var n = System.Text.RegularExpressions.Regex.Match(why, @"Line: (\d+)"); at = n.Success ? int.Parse(n.Groups[1].Value) - 1 : -1; }
            if (at < 0 || at >= lines.Count) { if (why.Length > 0) yield return why; yield break; }
            yield return $"{why.Trim()} in {lines[at].Trim()}";
            lines[at] = "";
        }
    }

    public static Windows.UI.Color Of(uint argb) => Windows.UI.Color.FromArgb((byte)(argb >> 24), (byte)(argb >> 16), (byte)(argb >> 8), (byte)argb);
    public static Style Style(string name) => Known.TryGetValue(name, out var s) ? s : Known[name] = (Style)Application.Current.Resources[name];

    public static TextBlock Text(string text, string style = "Body", int lines = 0) => new() { Text = text, Style = Style(style), MaxLines = lines, TextTrimming = lines > 0 ? TextTrimming.CharacterEllipsis : TextTrimming.None, TextWrapping = lines == 1 ? TextWrapping.NoWrap : TextWrapping.Wrap };
    public static TextBlock Chosen(string text, string style = "Body") { var t = Text(text, style); t.IsTextSelectionEnabled = true; return t; }
    private static FontFamily? icons;
    public static FontIcon Glyph(string name, double size = 16) => new() { Glyph = Icons.Of.GetValueOrDefault(name, name), FontSize = size * 1.1, FontFamily = icons ??= (FontFamily)Application.Current.Resources["EeveeIcons"] };

    public static StackPanel Stack(double gap, params UIElement?[] all) => Fill(new StackPanel { Spacing = gap }, all);
    public static StackPanel Side(double gap, params UIElement?[] all) => Fill(new StackPanel { Spacing = gap, Orientation = Orientation.Horizontal }, all);
    private static StackPanel Fill(StackPanel p, UIElement?[] all) { foreach (var one in all) if (one is not null) p.Children.Add(one); return p; }

    public static Grid Spread(double gap, params (FrameworkElement What, bool Wide)[] all)
    {
        var g = new Grid { ColumnSpacing = gap };
        foreach (var (what, wide) in all)
        {
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = wide ? new GridLength(1, GridUnitType.Star) : GridLength.Auto });
            Grid.SetColumn(what, g.ColumnDefinitions.Count - 1);
            if (what.VerticalAlignment == VerticalAlignment.Stretch) what.VerticalAlignment = VerticalAlignment.Center;
            g.Children.Add(what);
        }
        return g;
    }

    public static Border Boxed(string style, UIElement inside, Thickness? pad = null) { var b = new Border { Style = Style(style), Child = inside }; if (pad is { } p) b.Padding = p; return b; }
    public static Thickness All(double n) => new(n);

    public static Button Press(string text, Action act, bool main = false)
    {
        var b = new Button { Content = text };
        if (main) b.Style = Style("Main");
        b.Click += (_, _) => act();
        return b;
    }

    public static Button Icon(string glyph, string name, Action act, double size = 18)
    {
        var b = new Button { Content = Glyph(glyph, size), Style = Style("Icon") };
        AutomationProperties.SetName(b, name);
        ToolTipService.SetToolTip(b, name);
        b.Click += (_, _) => act();
        return b;
    }

    public static Image Logo(Service service, double size = 20)
    {
        var image = new Image { Width = size, Height = size };
        void Draw() => _ = Load(image, service.Id switch { "own" => "ollama", "chatgpt" => "openai", var id => id }, image.ActualTheme == ElementTheme.Dark);
        image.Loaded += (_, _) => Draw();
        image.ActualThemeChanged += (_, _) => Draw();
        return image;
    }

    private static async Task Load(Image into, string name, bool dark)
    {
        try
        {
            var svg = await File.ReadAllTextAsync(Path.Combine(AppContext.BaseDirectory, "Logos", name + ".svg"));
            if (dark) svg = svg.Replace("#000000", "#ffffff").Replace("#000", "#fff").Replace("currentColor", "#fff");
            if (!svg.Contains("fill=", StringComparison.Ordinal) && dark) svg = svg.Replace("<svg", "<svg fill=\"#fff\"");
            using var stream = new InMemoryRandomAccessStream();
            using (var writer = new DataWriter(stream)) { writer.WriteString(svg); await writer.StoreAsync(); writer.DetachStream(); }
            stream.Seek(0);
            var source = new SvgImageSource { RasterizePixelWidth = into.Width * 2, RasterizePixelHeight = into.Height * 2 };
            await source.SetSourceAsync(stream);
            into.Source = source;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException) { }
    }

    public static void Hovering(FrameworkElement over, UIElement shows)
    {
        shows.Opacity = 0;
        shows.OpacityTransition = new ScalarTransition { Duration = TimeSpan.FromMilliseconds(120) };
        over.PointerEntered += (_, _) => shows.Opacity = 1;
        over.PointerExited += (_, _) => shows.Opacity = 0;
        shows.GotFocus += (_, _) => shows.Opacity = 1;
        shows.LostFocus += (_, _) => shows.Opacity = 0;
    }
}
