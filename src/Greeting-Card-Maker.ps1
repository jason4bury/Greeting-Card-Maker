<#
.SYNOPSIS
    Greeting Card Maker - Make folded birthday, Christmas and other cards with your own picture and words, plus a matching envelope, ready to print.

.DESCRIPTION
    PowerShell/WPF tool for making and printing greeting cards.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Greeting Card Maker v<version>\" release folders, their zips and
                                        "Greeting Card Maker.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Greeting Card Maker

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Greeting Card Maker v<version>".
$script:AppName     = 'Greeting Card Maker'
$script:AppVersion  = '1.04'
$script:Description = 'PowerShell/WPF tool for making and printing greeting cards'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Greeting-Card-Maker'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Greeting-Card-Maker'   # taskbar ID; the shortcut made by New-GreetingCardMakerShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Greeting Card Maker v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }


Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, Microsoft.VisualBasic, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look = 'Light'
        Folders = @()            # not used
        TurnInside = 'False'     # print the inside turned round (for printers that need it)
        Window = ''              # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                if ($p.Name -eq 'Folders') { $s.Folders = @($p.Value | ForEach-Object { $_ } | Where-Object { $_ } | ForEach-Object { [string]$_ }) }
                else { $s[$p.Name] = [string]$p.Value }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    # Folders is always written as a list (one folder must not turn into a plain string).
    $o = [pscustomobject]@{ Look = $script:Settings.Look; Folders = [object[]]@($script:Settings.Folders | Where-Object { $_ }); Window = $script:Settings.Window; TurnInside = $script:Settings.TurnInside }
    try { ConvertTo-Json -InputObject $o -Depth 4 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}
# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no Windows look setting saved: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#111619'; Card = '#182024'; Line = '#2A363C'; ScrollThumb = '#2A363C'; Ink = '#E4ECEF'; Soft = '#97A7AE'; Accent = '#3B8FD1'; AccentInk = '#FFFFFF'
       Field = '#0F1416'; Hover = '#202B30'; Select = '#1D3A52'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D'; Band = '#151C1F' }
} else {
    @{ Page = '#F3F6F8'; Card = '#FFFFFF'; Line = '#D7DFE4'; ScrollThumb = '#818D95'; Ink = '#1A2329'; Soft = '#56656E'; Accent = '#1F68A8'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Hover = '#ECF3F8'; Select = '#D6E6F4'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F'; Band = '#E9EFF3' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('GcmDwm' -as [type])) { Add-Type -Namespace '' -Name 'GcmDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][GcmDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes, tick boxes,
# drop-down lists and list rows.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Accent}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Accent}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <TextBox x:Name="MsgInput" Height="34" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}

function Read-AppText {
    <# Asks for a line of text. Returns it, or $null when cancelled. #>
    param([string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$YesText = 'OK', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $box = $w.FindName('MsgInput'); $box.Visibility = 'Visible'; $box.Text = $Value
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText; $no.Content = 'Cancel'
    $script:MsgAnswer = $null
    $yes.Add_Click({ $script:MsgAnswer = $box.Text; $w.Close() })
    $no.Add_Click({ $w.Close() })
    $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() })
    [void]$w.ShowDialog()
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Greeting-Card-Maker.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX






# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Greeting Card Maker makes a folded card (A5, printed on a sheet of A4 and folded in half) for a birthday, Christmas or any other day, with your own picture and words, and a matching envelope with the address on it. It's all ready to print on your own printer.
## Starting a card
Pick the occasion at the top and press New card: Birthday, Christmas, Anniversary, Thank you, Get well soon, New baby, Wedding, or Blank. Each starts with its own colours, pattern and words, which you can change.
- Open... and Save keep cards to come back to (in Documents\Greeting Cards); Save as... saves a copy under another name.
## The pages
The tabs above the card are its pages: Front, Inside left, Inside right, Back and Envelope. Pick one to change it.

=== Making it yours
## Colours and patterns
- Pattern scatters balloons, stars, snowflakes, hearts or confetti across the page. Just a corner keeps the pattern smaller, in the top left corner.
- For colours, choose what to colour (the top or bottom of the background, the pattern, or the words you've picked) and click a colour; More colours... has every colour.
- Pattern in many colours puts the pattern back in lots of different colours.
## Your picture
- Add picture... puts a photo on the page. Drag it to move it.
- Picture size makes it bigger or smaller; Fill the page covers the whole page with it; White frame puts a white border round it, like a print.
- Remove takes it off again.
## Words
- Click words on the card to pick them, then change them in the box on the right: the words themselves, the font, the size, bold and italic, and left, centre or right.
- Drag them on the card to move them.
- Add words puts new words on the page; Remove takes the picked ones off.

=== Printing
## Printing the card
A card is printed on both sides of one sheet of A4 (thin card, about 200 gsm, works best):
1. Print outside prints the back and the front side by side.
2. Put the sheet back in the printer to print on the other side, then press Print inside. Which way round it goes depends on the printer: try once on plain paper first. If the inside comes out upside down, tick Turn the inside round and print it again.
3. Fold it in half along the middle, with the front on the outside.
## Envelope, PDF and picture
- Print envelope prints the address side on a C5 envelope (the size for an A5 card): feed the envelope as your printer's manual shows.
- To make a PDF instead, choose Microsoft Print to PDF in the print box.
- Save picture... saves the front as a picture, for sending by email or message.

=== More
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region CARD
# ---------------------------------------------------------------------------
#  A card: five pages (front, inside left and right, back, envelope), each with
#  a background, a pattern, a picture and words. Sizes are in millimetres.
# ---------------------------------------------------------------------------
$script:MM = 96 / 25.4                     # screen units per millimetre
$script:PageW = 148; $script:PageH = 210   # A5 card page
$script:EnvW = 229; $script:EnvH = 162     # C5 envelope
$script:PageNames = [ordered]@{ Front = 'Front'; InsideLeft = 'Inside left'; InsideRight = 'Inside right'; Back = 'Back'; Envelope = 'Envelope' }
$script:CardFolder = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Greeting Cards'
$script:Palette16 = '#FFFFFF', '#FFF6E5', '#FFE8A3', '#FFB3C7', '#E8A0B8', '#F2C14E', '#E8833A', '#E83A5C', '#B3261E', '#8E3BD6', '#3A5BD9', '#7FB8E8',
                    '#BCD8F5', '#BFE0CB', '#2E9D62', '#1E5B3A', '#0E3A24', '#5A4632', '#8A8F98', '#2B2B2B', '#000000'

function New-Words([string]$Text, [double]$X, [double]$Y, [double]$W, [double]$Size, [string]$Colour, [string]$Font = 'Segoe Print', [string]$Align = 'Center', [bool]$Bold = $false) {
    return [pscustomobject]@{ Text = $Text; X = $X; Y = $Y; W = $W; Size = $Size; Colour = $Colour; Font = $Font; Align = $Align; Bold = $Bold; Italic = $false }
}

function New-Page([string]$Bg1, [string]$Bg2, [string]$Pattern, [string]$PatternColour, $Words) {
    return [pscustomobject]@{ Bg1 = $Bg1; Bg2 = $Bg2; Pattern = $Pattern; PatternColour = $PatternColour; Picture = $null; Texts = @($Words) }
}

function New-Card([string]$Occasion) {
    <# A ready-made card for the occasion: colours, pattern and words to start from. #>
    $o = switch ($Occasion) {
        'Christmas'     { @{ B1 = '#1E5B3A'; B2 = '#0E3A24'; P = 'Snowflakes'; PC = '#FFFFFF'; T = 'Merry Christmas'; TC = '#F2C14E'; In = "Wishing you a very merry Christmas`nand a happy New Year`n`nwith love from" } }
        'Anniversary'   { @{ B1 = '#FFE4EC'; B2 = '#E8A0B8'; P = 'Hearts'; PC = '#E83A5C'; T = 'Happy Anniversary'; TC = '#B3261E'; In = "Here's to you both`nand many more happy years`n`nwith love from" } }
        'Thank you'     { @{ B1 = '#EAF6EE'; B2 = '#BFE0CB'; P = 'Confetti'; PC = ''; T = 'Thank You'; TC = '#1E5B3A'; In = "Thank you so much`n`nwith love from" } }
        'Get well soon' { @{ B1 = '#EAF2FC'; B2 = '#BCD8F5'; P = 'Stars'; PC = '#F2C14E'; T = 'Get Well Soon'; TC = '#3A5BD9'; In = "Thinking of you`nand hoping you're feeling better soon`n`nwith love from" } }
        'New baby'      { @{ B1 = '#EAF4FF'; B2 = '#FDE8F1'; P = 'Stars'; PC = '#7FB8E8'; T = 'Welcome, little one'; TC = '#3A5BD9'; In = "Congratulations on your new arrival`n`nwith love from" } }
        'Wedding'       { @{ B1 = '#FFFFFF'; B2 = '#F3EDE3'; P = 'Hearts'; PC = '#D9C7A3'; T = 'On Your Wedding Day'; TC = '#5A4632'; In = "Wishing you a lifetime of love and happiness`n`nwith love from" } }
        'Blank'         { @{ B1 = '#FFFFFF'; B2 = '#FFFFFF'; P = 'None'; PC = ''; T = ''; TC = '#2B2B2B'; In = '' } }
        default         { @{ B1 = '#FFF1C4'; B2 = '#FFB3C7'; P = 'Balloons'; PC = ''; T = 'Happy Birthday!'; TC = '#B3261E'; In = "Wishing you a wonderful day`n`nwith love from" } }
    }
    $front = New-Page $o.B1 $o.B2 $o.P $o.PC @($(if ($o.T) { New-Words $o.T 10 118 128 40 $o.TC 'Segoe Print' 'Center' $true }))
    $inL = New-Page '#FFFFFF' '#FFFFFF' 'None' '' @()
    $inR = New-Page '#FFFFFF' $(if ($o.B1 -eq '#FFFFFF') { '#FFFFFF' } else { '#FFFDF8' }) 'None' '' @($(if ($o.In) { New-Words $o.In 14 70 120 18 '#2B2B2B' 'Segoe Print' 'Center' }))
    $back = New-Page '#FFFFFF' '#FFFFFF' 'None' '' @(New-Words '♥' 64 182 20 14 $o.TC 'Segoe UI Symbol' 'Center')
    $env = New-Page '#FFFFFF' '#FFFFFF' $(if ($o.P -eq 'None') { 'None' } else { "$($o.P) corner" }) $o.PC @(New-Words "Name`nHouse and street`nTown`nPostcode" 95 70 120 16 '#2B2B2B' 'Segoe Print' 'Left')
    return [pscustomobject]@{ Occasion = $(if ($Occasion) { $Occasion } else { 'Birthday' }); Pages = [pscustomobject]@{ Front = $front; InsideLeft = $inL; InsideRight = $inR; Back = $back; Envelope = $env } }
}

function Get-PageSize([string]$Name) { if ($Name -eq 'Envelope') { return @($script:EnvW, $script:EnvH) } else { return @($script:PageW, $script:PageH) } }

function Get-Colour([string]$Hex, [string]$Fallback = '#000000') {
    try { return [Windows.Media.ColorConverter]::ConvertFromString($(if ($Hex) { $Hex } else { $Fallback })) } catch { return [Windows.Media.ColorConverter]::ConvertFromString($Fallback) }   # not a colour: use the fallback one
}

$script:ImageCache = @{}
function Get-PictureSource([string]$Data) {
    <# A picture kept in the card (base64), decoded once. #>
    if (-not $Data) { return $null }
    $key = $Data.Length.ToString() + $Data.Substring(0, [Math]::Min(64, $Data.Length))
    if ($script:ImageCache.ContainsKey($key)) { return $script:ImageCache[$key] }
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit(); $img.StreamSource = New-Object IO.MemoryStream (, [Convert]::FromBase64String($Data)); $img.CacheOption = 'OnLoad'; $img.EndInit(); $img.Freeze()
    $script:ImageCache[$key] = $img
    return $img
}
#endregion CARD

#region DRAWING
# ---------------------------------------------------------------------------
#  Drawing a page (used on screen and for printing)
# ---------------------------------------------------------------------------
function Add-Decoration([Windows.Controls.Canvas]$C, [string]$Pattern, [string]$Colour, [double]$W, [double]$H, [int]$Seed) {
    <# Balloons, stars, snowflakes, hearts or confetti, scattered the same way every time (the seed). "... corner" keeps them to the top left. #>
    if (-not $Pattern -or $Pattern -eq 'None') { return }
    $corner = $Pattern -like '* corner'
    $kind = $Pattern -replace ' corner$', ''
    $rnd = New-Object Random $Seed
    # A corner pattern is drawn smaller (scaled down), in the top left of the page.
    $T = $C
    if ($corner) { $T = New-Object Windows.Controls.Canvas; $T.RenderTransform = New-Object Windows.Media.ScaleTransform 0.55, 0.55; [void]$C.Children.Add($T) }
    $many = '#E83A5C', '#F2C14E', '#3A5BD9', '#2E9D62', '#8E3BD6', '#E8833A', '#7FB8E8'
    $pick = { if ($Colour) { $Colour } else { $many[$rnd.Next($many.Count)] } }
    $count = switch ($kind) { 'Balloons' { 7 } 'Confetti' { 70 } 'Snowflakes' { 26 } default { 22 } }
    if ($corner) { $count = [Math]::Max(4, [int]($count / 3)) }
    for ($i = 0; $i -lt $count; $i++) {
        $x = if ($corner) { $rnd.NextDouble() * $W * 0.55 } else { $rnd.NextDouble() * $W }
        $y = if ($corner) { $rnd.NextDouble() * $H * 0.6 } elseif ($kind -eq 'Balloons') { $rnd.NextDouble() * $H * 0.45 } else { $rnd.NextDouble() * $H }
        $col = New-Object Windows.Media.SolidColorBrush (Get-Colour (& $pick))
        switch ($kind) {
            'Balloons' {
                $r = $script:MM * (9 + $rnd.NextDouble() * 6)
                $string = New-Object Windows.Shapes.Path
                $string.Data = [Windows.Media.Geometry]::Parse(("M {0},{1} Q {2},{3} {0},{4}" -f [int]$x, [int]($y + $r * 1.2), [int]($x + $r * 0.4), [int]($y + $r * 2.2), [int]($y + $r * 3.4)))
                $string.Stroke = New-Object Windows.Media.SolidColorBrush (Get-Colour '#8A8F98'); $string.StrokeThickness = 1.2
                [void]$T.Children.Add($string)
                $e = New-Object Windows.Shapes.Ellipse; $e.Width = $r * 2; $e.Height = $r * 2.4; $e.Fill = $col; $e.Opacity = 0.92
                [Windows.Controls.Canvas]::SetLeft($e, $x - $r); [Windows.Controls.Canvas]::SetTop($e, $y - $r * 1.2); [void]$T.Children.Add($e)
                $shine = New-Object Windows.Shapes.Ellipse; $shine.Width = $r * 0.5; $shine.Height = $r * 0.7; $shine.Fill = [Windows.Media.Brushes]::White; $shine.Opacity = 0.45
                [Windows.Controls.Canvas]::SetLeft($shine, $x - $r * 0.6); [Windows.Controls.Canvas]::SetTop($shine, $y - $r * 0.8); [void]$T.Children.Add($shine)
            }
            'Stars' {
                $r = $script:MM * (2 + $rnd.NextDouble() * 4); $pts = New-Object Windows.Media.PointCollection
                for ($k = 0; $k -lt 10; $k++) { $a = [Math]::PI / 5 * $k - [Math]::PI / 2; $rr = if ($k % 2) { $r * 0.45 } else { $r }; $pts.Add((New-Object Windows.Point ($x + $rr * [Math]::Cos($a)), ($y + $rr * [Math]::Sin($a)))) }
                $pg = New-Object Windows.Shapes.Polygon; $pg.Points = $pts; $pg.Fill = $col; $pg.Opacity = 0.85; [void]$T.Children.Add($pg)
            }
            'Snowflakes' {
                $r = $script:MM * (2 + $rnd.NextDouble() * 4); $sb = New-Object Text.StringBuilder
                for ($k = 0; $k -lt 6; $k++) {
                    $a = [Math]::PI / 3 * $k; $ex = $x + $r * [Math]::Cos($a); $ey = $y + $r * [Math]::Sin($a)
                    [void]$sb.AppendFormat([Globalization.CultureInfo]::InvariantCulture, 'M {0:0.#},{1:0.#} L {2:0.#},{3:0.#} ', $x, $y, $ex, $ey)
                    $mx = $x + $r * 0.6 * [Math]::Cos($a); $my = $y + $r * 0.6 * [Math]::Sin($a)
                    foreach ($d in -0.6, 0.6) { [void]$sb.AppendFormat([Globalization.CultureInfo]::InvariantCulture, 'M {0:0.#},{1:0.#} L {2:0.#},{3:0.#} ', $mx, $my, ($mx + $r * 0.3 * [Math]::Cos($a + $d)), ($my + $r * 0.3 * [Math]::Sin($a + $d))) }
                }
                $p = New-Object Windows.Shapes.Path; $p.Data = [Windows.Media.Geometry]::Parse($sb.ToString()); $p.Stroke = $col; $p.StrokeThickness = [Math]::Max(1, $r / 9); $p.StrokeStartLineCap = 'Round'; $p.StrokeEndLineCap = 'Round'; $p.Opacity = 0.8
                [void]$T.Children.Add($p)
            }
            'Hearts' {
                $r = $script:MM * (2.5 + $rnd.NextDouble() * 4)
                $g = [Windows.Media.Geometry]::Parse(("M {0},{1} C {2},{3} {4},{5} {0},{6} C {7},{5} {8},{3} {0},{1} Z" -f [int]$x, [int]($y + $r), [int]($x - $r * 1.5), [int]($y), [int]($x - $r * 0.8), [int]($y - $r * 1.2), [int]($y - $r * 0.4), [int]($x + $r * 0.8), [int]($x + $r * 1.5)))
                $p = New-Object Windows.Shapes.Path; $p.Data = $g; $p.Fill = $col; $p.Opacity = 0.75; [void]$T.Children.Add($p)
            }
            'Confetti' {
                $rect = New-Object Windows.Shapes.Rectangle; $rect.Width = $script:MM * (1.5 + $rnd.NextDouble() * 2); $rect.Height = $script:MM * (0.8 + $rnd.NextDouble()); $rect.Fill = $col; $rect.Opacity = 0.85
                $rect.RenderTransform = New-Object Windows.Media.RotateTransform ($rnd.Next(0, 180))
                [Windows.Controls.Canvas]::SetLeft($rect, $x); [Windows.Controls.Canvas]::SetTop($rect, $y); [void]$T.Children.Add($rect)
            }
        }
    }
}

function New-PageCanvas($Page, [string]$Name, [switch]$Editor) {
    <# The page drawn at its real size (in screen units: millimetres x 96/25.4). In the editor, the picture and words carry tags for picking and dragging. #>
    $size = Get-PageSize $Name
    $W = $size[0] * $script:MM; $H = $size[1] * $script:MM
    $c = New-Object Windows.Controls.Canvas
    $c.Width = $W; $c.Height = $H; $c.ClipToBounds = $true
    $c.Background = New-Object Windows.Media.LinearGradientBrush (Get-Colour $Page.Bg1 '#FFFFFF'), (Get-Colour $Page.Bg2 '#FFFFFF'), 90.0
    Add-Decoration $c $Page.Pattern $Page.PatternColour $W $H (([int][char]$Name[0]) * 97 + $Name.Length * 13)
    $pic = $Page.Picture
    if ($pic -and $pic.Data) {
        $src = Get-PictureSource $pic.Data
        $img = New-Object Windows.Controls.Image
        $img.Source = $src; $img.Stretch = 'UniformToFill'
        $img.Width = $pic.W * $script:MM; $img.Height = $pic.H * $script:MM
        $holder = New-Object Windows.Controls.Border
        $holder.Child = $img; $holder.ClipToBounds = $true
        if ($pic.Frame) { $holder.BorderBrush = [Windows.Media.Brushes]::White; $holder.BorderThickness = New-Object Windows.Thickness (3 * $script:MM); $holder.Background = [Windows.Media.Brushes]::White
            # A drawn shadow (a blur effect here gets scaled up with the preview and can freeze the window).
            $shadow = New-Object Windows.Controls.Border; $shadow.Width = $img.Width + 6 * $script:MM; $shadow.Height = $img.Height + 6 * $script:MM
            $shadow.Background = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromArgb(0x30, 0, 0, 0))
            [Windows.Controls.Canvas]::SetLeft($shadow, $pic.X * $script:MM + 0.8 * $script:MM); [Windows.Controls.Canvas]::SetTop($shadow, $pic.Y * $script:MM + 0.8 * $script:MM)
            [void]$c.Children.Add($shadow) }
        [Windows.Controls.Canvas]::SetLeft($holder, $pic.X * $script:MM); [Windows.Controls.Canvas]::SetTop($holder, $pic.Y * $script:MM)
        if ($Editor) { $holder.Tag = 'Picture'; $holder.Cursor = [Windows.Input.Cursors]::SizeAll; if ($script:Selected -eq 'Picture') { $holder.BorderBrush = Get-Brush 'Accent'; $holder.BorderThickness = New-Object Windows.Thickness ([Math]::Max(2, $(if ($pic.Frame) { 3 * $script:MM } else { 2 }))) } }
        [void]$c.Children.Add($holder)
    }
    $i = 0
    foreach ($t in @($Page.Texts)) {
        if (-not $t) { $i++; continue }
        $tb = New-Object Windows.Controls.TextBlock
        $tb.Text = $t.Text; $tb.TextWrapping = 'Wrap'
        try { $tb.FontFamily = New-Object Windows.Media.FontFamily $t.Font } catch { Write-Verbose 'font' }
        $tb.FontSize = [double]$t.Size * 96 / 72
        $tb.Foreground = New-Object Windows.Media.SolidColorBrush (Get-Colour $t.Colour '#2B2B2B')
        $tb.FontWeight = if ($t.Bold) { 'Bold' } else { 'Normal' }
        $tb.FontStyle = if ($t.Italic) { 'Italic' } else { 'Normal' }
        $tb.TextAlignment = $t.Align
        $box = New-Object Windows.Controls.Border
        $box.Child = $tb; $box.Width = [double]$t.W * $script:MM; $box.Padding = New-Object Windows.Thickness 4
        [Windows.Controls.Canvas]::SetLeft($box, [double]$t.X * $script:MM); [Windows.Controls.Canvas]::SetTop($box, [double]$t.Y * $script:MM)
        if ($Editor) {
            $box.Tag = "Text$i"; $box.Cursor = [Windows.Input.Cursors]::SizeAll; $box.Background = [Windows.Media.Brushes]::Transparent
            $box.BorderThickness = New-Object Windows.Thickness 1.5
            $box.BorderBrush = if ($script:Selected -eq "Text$i") { Get-Brush 'Accent' } else { New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromArgb(0x40, 0x80, 0x80, 0x80)) }
        }
        [void]$c.Children.Add($box)
        $i++
    }
    return $c
}
#endregion DRAWING

#region EDITOR
# ---------------------------------------------------------------------------
#  The editor: one page at a time, with the picture and words to pick and drag
# ---------------------------------------------------------------------------
$script:Card = $null
$script:PageName = 'Front'
$script:Selected = $null     # 'Picture', 'Text0', 'Text1' ...
$script:CardPath = $null
$script:Dirty = $false

function Get-Page { return $script:Card.Pages.($script:PageName) }

function Get-SelectedWords {
    if ($script:Selected -notlike 'Text*') { return $null }
    $i = [int]$script:Selected.Substring(4)
    $list = @((Get-Page).Texts)
    if ($i -lt $list.Count) { return $list[$i] } else { return $null }
}

function Set-Dirty { $script:Dirty = $true; Update-Title }
function Update-Title { $script:Window.Title = "$(if ($script:Dirty) { '* ' })$(if ($script:CardPath) { [IO.Path]::GetFileNameWithoutExtension($script:CardPath) + ' - ' })$script:AppName v$script:AppVersion" }

function Show-Card {
    <# Draws the page being edited, and brings the controls on the right up to date. #>
    $ui = $script:UI
    $page = Get-Page
    $c = New-PageCanvas $page $script:PageName -Editor
    $c.Add_MouseLeftButtonDown({ param($s, $e) Invoke-Safely { Start-Drag $s $e } })
    $c.Add_MouseMove({ param($s, $e) Move-Drag $s $e })
    $c.Add_MouseLeftButtonUp({ param($s, $e) Stop-Drag $s $e })
    $ui.CardHost.Child = $c
    $script:Loading = $true
    try {
        $ui.CmbPattern.SelectedItem = @($ui.CmbPattern.Items | Where-Object { $_.Content -eq ($page.Pattern -replace ' corner$', '') })[0]
        $ui.ChkCorner.IsChecked = $page.Pattern -like '* corner'
        $pic = $page.Picture
        $ui.PicPanel.Visibility = if ($pic) { 'Visible' } else { 'Collapsed' }
        $ui.BtnAddPicture.Content = if ($pic) { 'Change picture...' } else { 'Add picture...' }
        if ($pic) { $ui.SldPicture.Value = $pic.W; $ui.ChkFrame.IsChecked = [bool]$pic.Frame }
        $items = @(); $i = 0
        foreach ($t in @($page.Texts)) { if ($t) { $items += [pscustomobject]@{ Key = "Text$i"; Name = (($t.Text -split "`n")[0]).Trim() } }; $i++ }
        $ui.LstWords.ItemsSource = $items
        $ui.LstWords.SelectedItem = @($items | Where-Object { $_.Key -eq $script:Selected })[0]
        $w = Get-SelectedWords
        $ui.WordsPanel.Visibility = if ($w) { 'Visible' } else { 'Collapsed' }
        if ($w) {
            if ($ui.TxtWords.Text -ne $w.Text) { $ui.TxtWords.Text = $w.Text }
            $ui.CmbFont.SelectedItem = @($ui.CmbFont.Items | Where-Object { $_ -eq $w.Font })[0]
            if (-not $ui.CmbFont.SelectedItem) { $ui.CmbFont.Text = $w.Font }
            $ui.SldSize.Value = [double]$w.Size; $ui.TxtSizeValue.Text = "$([int]$w.Size) pt"
            $ui.SldWidth.Value = [double]$w.W
            $ui.ChkBold.IsChecked = [bool]$w.Bold; $ui.ChkItalic.IsChecked = [bool]$w.Italic
            $ui.CmbAlign.SelectedIndex = switch ($w.Align) { 'Left' { 0 } 'Right' { 2 } default { 1 } }
        }
        $ui.BtnRemoveWords.IsEnabled = [bool]$w
        $ui.TxtColourFor.Text = switch ($ui.CmbColourFor.SelectedIndex) { 0 { $page.Bg1 } 1 { $page.Bg2 } 2 { $(if ($page.PatternColour) { $page.PatternColour } else { 'many colours' }) } default { $(if ($w) { $w.Colour } else { 'pick some words first' }) } }
        $sz = Get-PageSize $script:PageName
        $ui.TxtPageSize.Text = if ($script:PageName -eq 'Envelope') { "C5 envelope, $($sz[0]) x $($sz[1]) mm" } else { "A5 card page, $($sz[0]) x $($sz[1]) mm" }
    } finally { $script:Loading = $false }
}

function Start-Drag($Canvas, $E) {
    <# Picks the picture or words under the mouse, ready to drag. #>
    $el = $E.OriginalSource
    while ($el -and -not ($el -is [Windows.Controls.Border] -and $el.Tag)) { if ($el -eq $Canvas) { $el = $null; break }; $el = [Windows.Media.VisualTreeHelper]::GetParent($el) }
    $tag = if ($el) { [string]$el.Tag } else { $null }
    if ($tag -ne $script:Selected) { $script:Selected = $tag; Show-Card; $Canvas = $script:UI.CardHost.Child; if ($tag) { $el = @($Canvas.Children | Where-Object { $_.Tag -eq $tag })[0] } }
    if (-not $tag -or -not $el) { return }
    $item = if ($tag -eq 'Picture') { (Get-Page).Picture } else { Get-SelectedWords }
    $p = $E.GetPosition($Canvas)
    $script:Drag = @{ Element = $el; Item = $item; StartX = $p.X; StartY = $p.Y; ItemX = [double]$item.X; ItemY = [double]$item.Y; Moved = $false }
    [void]$Canvas.CaptureMouse()
}

function Move-Drag($Canvas, $E) {
    $d = $script:Drag
    if (-not $d) { return }
    $p = $E.GetPosition($Canvas)
    $dx = ($p.X - $d.StartX) / $script:MM; $dy = ($p.Y - $d.StartY) / $script:MM
    if ([Math]::Abs($dx) + [Math]::Abs($dy) -lt 0.5 -and -not $d.Moved) { return }
    $d.Moved = $true
    $d.Item.X = [Math]::Round($d.ItemX + $dx, 1); $d.Item.Y = [Math]::Round($d.ItemY + $dy, 1)
    [Windows.Controls.Canvas]::SetLeft($d.Element, $d.Item.X * $script:MM); [Windows.Controls.Canvas]::SetTop($d.Element, $d.Item.Y * $script:MM)
}

function Stop-Drag($Canvas, $E) {
    $d = $script:Drag
    $script:Drag = $null
    $Canvas.ReleaseMouseCapture()
    if ($d -and $d.Moved) { Set-Dirty }
}

function Set-Colour([string]$Hex) {
    $page = Get-Page
    switch ($script:UI.CmbColourFor.SelectedIndex) {
        0 { $page.Bg1 = $Hex }
        1 { $page.Bg2 = $Hex }
        2 { $page.PatternColour = $Hex }
        default { $w = Get-SelectedWords; if (-not $w) { Set-Status 'Click some words on the card first, then a colour.' 'Warn'; return }; $w.Colour = $Hex }
    }
    Set-Dirty; Show-Card
}

function Add-Picture {
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Choose a picture'; $dlg.Filter = 'Pictures (*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif)|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.tif;*.tiff|All files (*.*)|*.*'
    $dlg.InitialDirectory = [Environment]::GetFolderPath('MyPictures')
    if (-not $dlg.ShowDialog($script:Window)) { return }
    Set-PictureFile $dlg.FileName
}

function Set-PictureFile([string]$Path) {
    <# Keeps the picture inside the card (made no bigger than needed for printing), sized to fit the page. #>
    $src = New-Object Windows.Media.Imaging.BitmapImage
    $src.BeginInit(); $src.UriSource = [Uri]$Path; $src.CacheOption = 'OnLoad'; $src.DecodePixelWidth = 0; $src.EndInit(); $src.Freeze()
    # Big photos are shrunk to about 2400 pixels across: plenty for 300 dpi on an A5 page.
    $scale = [Math]::Min(1.0, 2400.0 / [Math]::Max($src.PixelWidth, $src.PixelHeight))
    $bmp = if ($scale -lt 1) { New-Object Windows.Media.Imaging.TransformedBitmap $src, (New-Object Windows.Media.ScaleTransform $scale, $scale) } else { $src }
    $enc = New-Object Windows.Media.Imaging.JpegBitmapEncoder; $enc.QualityLevel = 90
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bmp))
    $ms = New-Object IO.MemoryStream; $enc.Save($ms)
    $data = [Convert]::ToBase64String($ms.ToArray()); $ms.Dispose()
    $size = Get-PageSize $script:PageName
    $ratio = $src.PixelHeight / [Math]::Max(1, $src.PixelWidth)
    $w = $size[0] * 0.8; $h = $w * $ratio
    if ($h -gt $size[1] * 0.55) { $h = $size[1] * 0.55; $w = $h / $ratio }
    $page = Get-Page
    $page.Picture = [pscustomobject]@{ Data = $data; X = [Math]::Round(($size[0] - $w) / 2, 1); Y = 14; W = [Math]::Round($w, 1); H = [Math]::Round($h, 1); Frame = $true; Ratio = $ratio }
    $script:Selected = 'Picture'
    Set-Dirty; Show-Card
    Set-Status 'Picture added: drag it to move it, and use Picture size to make it bigger or smaller.' 'Good'
}

function Set-PictureSize([double]$W) {
    $pic = (Get-Page).Picture
    if (-not $pic) { return }
    $ratio = if ($pic.Ratio) { [double]$pic.Ratio } else { [double]$pic.H / [Math]::Max(1, [double]$pic.W) }
    $pic.W = [Math]::Round($W, 1); $pic.H = [Math]::Round($W * $ratio, 1)
    Set-Dirty; Show-Card
}

function Set-PictureFill {
    $pic = (Get-Page).Picture
    if (-not $pic) { return }
    $size = Get-PageSize $script:PageName
    $pic.X = 0; $pic.Y = 0; $pic.W = $size[0]; $pic.H = $size[1]; $pic.Frame = $false; $pic.Ratio = $size[1] / $size[0]
    Set-Dirty; Show-Card
}

function Add-Words {
    $size = Get-PageSize $script:PageName
    $page = Get-Page
    $page.Texts = @(@($page.Texts | Where-Object { $_ }) + (New-Words 'Your words' 14 ($size[1] * 0.45) ($size[0] - 28) 22 '#2B2B2B'))
    $script:Selected = "Text$(@($page.Texts).Count - 1)"
    Set-Dirty; Show-Card
    $script:UI.TxtWords.Focus() | Out-Null; $script:UI.TxtWords.SelectAll()
}

function Remove-Selected {
    $page = Get-Page
    if ($script:Selected -eq 'Picture') { $page.Picture = $null }
    elseif ($script:Selected -like 'Text*') { $i = [int]$script:Selected.Substring(4); $list = @($page.Texts); $page.Texts = @(for ($k = 0; $k -lt $list.Count; $k++) { if ($k -ne $i) { $list[$k] } }) }
    else { return }
    $script:Selected = $null
    Set-Dirty; Show-Card
}

function Set-WordsProperty([string]$Name, $Value) {
    if ($script:Loading) { return }
    $w = Get-SelectedWords
    if (-not $w) { return }
    $w.$Name = $Value
    Set-Dirty; Show-Card
}
#endregion EDITOR

#region FILES
function Confirm-Discard {
    if (-not $script:Dirty) { return $true }
    return (Show-AppMessage 'This card has changes that aren''t saved. Carry on and lose them?' $script:AppName 'Lose the changes' 'Cancel')
}

function New-CardFromOccasion {
    if (-not (Confirm-Discard)) { return }
    $occ = [string]$script:UI.CmbOccasion.SelectedItem.Content
    $script:Card = New-Card $occ
    $script:CardPath = $null; $script:Dirty = $false; $script:Selected = $null
    $script:UI.LstPages.SelectedIndex = 0
    $script:PageName = 'Front'
    Show-Card; Update-Title
    Set-Status "A new $($occ.ToLowerInvariant()) card. Click the words to change them; Add picture... puts your own photo on it."
}

function Save-Card([switch]$As) {
    if ($As -or -not $script:CardPath) {
        New-Item -ItemType Directory -Path $script:CardFolder -Force | Out-Null
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Title = 'Save the card'; $dlg.Filter = 'Greeting cards (*.card)|*.card'; $dlg.InitialDirectory = $script:CardFolder
        $dlg.FileName = if ($script:CardPath) { [IO.Path]::GetFileName($script:CardPath) } else { "$($script:Card.Occasion) card" }
        if (-not $dlg.ShowDialog($script:Window)) { return $false }
        $script:CardPath = $dlg.FileName
    }
    ConvertTo-Json -InputObject $script:Card -Depth 8 -Compress | Set-Content -LiteralPath $script:CardPath -Encoding UTF8
    $script:Dirty = $false; Update-Title
    Write-AppLog "Saved $script:CardPath"
    Set-Status "Saved: $script:CardPath" 'Good'
    return $true
}

function Open-Card([string]$Path) {
    if (-not (Confirm-Discard)) { return }
    if (-not $Path) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Open a card'; $dlg.Filter = 'Greeting cards (*.card)|*.card'
        if (Test-Path -LiteralPath $script:CardFolder) { $dlg.InitialDirectory = $script:CardFolder }
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $Path = $dlg.FileName
    }
    $c = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($n in $script:PageNames.Keys) { $pg = $c.Pages.$n; if ($pg) { $pg.Texts = @($pg.Texts | ForEach-Object { $_ } | Where-Object { $_ }) } }
    $script:Card = $c; $script:CardPath = $Path; $script:Dirty = $false; $script:Selected = $null
    Show-Card; Update-Title
    Set-Status "Opened $([IO.Path]::GetFileName($Path))."
}

function Save-Picture {
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Save the front as a picture'; $dlg.Filter = 'PNG picture (*.png)|*.png|JPEG picture (*.jpg)|*.jpg'
    $dlg.FileName = "$($script:Card.Occasion) card"; $dlg.InitialDirectory = [Environment]::GetFolderPath('MyPictures')
    if (-not $dlg.ShowDialog($script:Window)) { return }
    Export-PagePicture 'Front' $dlg.FileName 200
    Set-Status "Saved the front as $($dlg.FileName)." 'Good'
}

function Export-PagePicture([string]$Name, [string]$Path, [int]$Dpi = 200) {
    $c = New-PageCanvas $script:Card.Pages.$Name $Name
    $c.Measure((New-Object Windows.Size $c.Width, $c.Height)); $c.Arrange((New-Object Windows.Rect 0, 0, $c.Width, $c.Height)); $c.UpdateLayout()
    $scale = $Dpi / 96.0
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]($c.Width * $scale)), ([int]($c.Height * $scale)), $Dpi, $Dpi, ([Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($c)
    $enc = if ($Path -match '\.jpe?g$') { New-Object Windows.Media.Imaging.JpegBitmapEncoder -Property @{ QualityLevel = 92 } } else { New-Object Windows.Media.Imaging.PngBitmapEncoder }
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create($Path); try { $enc.Save($fs) } finally { $fs.Close() }
}
#endregion FILES

#region PRINTING
function New-SheetDocument([string]$Side) {
    <# Outside: back on the left, front on the right. Inside: inside left and inside right. Envelope: the C5 envelope.
       A4 landscape (or the envelope's size), with small marks at the fold. #>
    $doc = New-Object Windows.Documents.FixedDocument
    if ($Side -eq 'Envelope') { $sw = $script:EnvW * $script:MM; $sh = $script:EnvH * $script:MM }
    else { $sw = 297 * $script:MM; $sh = 210 * $script:MM }
    $doc.DocumentPaginator.PageSize = New-Object Windows.Size $sw, $sh
    $fp = New-Object Windows.Documents.FixedPage
    $fp.Width = $sw; $fp.Height = $sh; $fp.Background = [Windows.Media.Brushes]::White
    $holder = New-Object Windows.Controls.Canvas; $holder.Width = $sw; $holder.Height = $sh
    switch ($Side) {
        'Envelope' { [void]$holder.Children.Add((New-PageCanvas $script:Card.Pages.Envelope 'Envelope')) }
        default {
            $left = if ($Side -eq 'Inside') { 'InsideLeft' } else { 'Back' }; $right = if ($Side -eq 'Inside') { 'InsideRight' } else { 'Front' }
            $l = New-PageCanvas $script:Card.Pages.$left $left; $r = New-PageCanvas $script:Card.Pages.$right $right
            [Windows.Controls.Canvas]::SetLeft($l, 0.5 * $script:MM); [Windows.Controls.Canvas]::SetLeft($r, 148.5 * $script:MM)
            [void]$holder.Children.Add($l); [void]$holder.Children.Add($r)
            foreach ($y in 0, ($sh - 4 * $script:MM)) {
                $tick = New-Object Windows.Shapes.Line; $tick.X1 = 148.5 * $script:MM; $tick.X2 = $tick.X1; $tick.Y1 = $y; $tick.Y2 = $y + 4 * $script:MM
                $tick.Stroke = [Windows.Media.Brushes]::Gray; $tick.StrokeThickness = 0.5; [void]$holder.Children.Add($tick)
            }
            if ($Side -eq 'Inside' -and $script:UI.ChkTurn.IsChecked) { $holder.RenderTransform = New-Object Windows.Media.RotateTransform 180, ($sw / 2), ($sh / 2) }
        }
    }
    [void]$fp.Children.Add($holder)
    $pc = New-Object Windows.Documents.PageContent
    ([Windows.Markup.IAddChild]$pc).AddChild($fp)
    [void]$doc.Pages.Add($pc)
    return $doc
}

function Invoke-Print([string]$Side) {
    $pd = New-Object Windows.Controls.PrintDialog
    if ($Side -eq 'Envelope') {
        try { $pd.PrintTicket.PageMediaSize = [System.Printing.PageMediaSize]::new([System.Printing.PageMediaSizeName]::ISOC5Envelope) } catch { Write-Verbose 'no envelope size' }
    } else {
        try { $pd.PrintTicket.PageMediaSize = [System.Printing.PageMediaSize]::new([System.Printing.PageMediaSizeName]::ISOA4) } catch { Write-Verbose 'no A4' }
    }
    try { $pd.PrintTicket.PageOrientation = [System.Printing.PageOrientation]::Landscape } catch { Write-Verbose 'no orientation' }
    if (-not $pd.ShowDialog()) { return }
    $doc = New-SheetDocument $Side
    $pd.PrintDocument($doc.DocumentPaginator, "$($script:Card.Occasion) card - $Side")
    Write-AppLog "Printed $Side"
    Set-Status $(switch ($Side) { 'Outside' { 'Printed the outside. Put the sheet back in to print on the other side, then press Print inside.' } 'Inside' { 'Printed the inside. Fold it in half with the front outside.' } default { 'Printed the envelope.' } }) 'Good'
}
#endregion PRINTING

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1280" Height="820" MinWidth="1060" MinHeight="620" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="Swatch" TargetType="Button">
      <Setter Property="Width" Value="26"/><Setter Property="Height" Value="26"/><Setter Property="Margin" Value="0,0,5,5"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="5"/>
        <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/><Setter TargetName="B" Property="BorderThickness" Value="2"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <DockPanel x:Name="Root">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSavePicture" Content="Save picture..." Style="{StaticResource Small}" ToolTip="Save the front as a picture, for email or messages"/>
          <Button x:Name="BtnPrintOutside" Style="{StaticResource Accent}" ToolTip="Prints the back and the front side by side on A4">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE749;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Print outside"/></StackPanel>
          </Button>
          <Button x:Name="BtnPrintInside" Content="Print inside" ToolTip="Prints the inside, on the other side of the same sheet"/>
          <Button x:Name="BtnPrintEnvelope" Content="Print envelope" Margin="0" ToolTip="Prints the address side of a C5 envelope"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <TextBlock Text="Greeting Card Maker" FontSize="20" FontWeight="SemiBold" VerticalAlignment="Center" Margin="0,0,20,0"/>
          <ComboBox x:Name="CmbOccasion" Width="150" Margin="0,0,8,0" SelectedIndex="0">
            <ComboBoxItem Content="Birthday"/><ComboBoxItem Content="Christmas"/><ComboBoxItem Content="Anniversary"/><ComboBoxItem Content="Thank you"/>
            <ComboBoxItem Content="Get well soon"/><ComboBoxItem Content="New baby"/><ComboBoxItem Content="Wedding"/><ComboBoxItem Content="Blank"/>
          </ComboBox>
          <Button x:Name="BtnNew" Content="New card" Style="{StaticResource Small}"/>
          <Button x:Name="BtnOpen" Content="Open..." Style="{StaticResource Small}"/>
          <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Small}"/>
          <Button x:Name="BtnSaveAs" Content="Save as..." Style="{StaticResource Small}"/>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <CheckBox x:Name="ChkTurn" Content="Turn the inside round" Margin="0,0,16,0" VerticalAlignment="Center" ToolTip="Tick this if the inside comes out upside down"/>
          <Button x:Name="BtnLook" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,12,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="400"/></Grid.ColumnDefinitions>

      <!-- The card -->
      <DockPanel>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,8">
          <TextBlock x:Name="TxtPageSize" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="12" VerticalAlignment="Center"/>
          <ListBox x:Name="LstPages" BorderThickness="0" Background="Transparent" SelectedIndex="0" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
            <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
            <ListBox.ItemContainerStyle>
              <Style TargetType="ListBoxItem">
                <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
                <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
                  <Border x:Name="P" Background="Transparent" CornerRadius="6" Padding="10,5,10,3" Margin="0,0,6,0">
                    <StackPanel><ContentPresenter Margin="0,0,0,4"/><Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/></StackPanel>
                  </Border>
                  <ControlTemplate.Triggers>
                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
                    <Trigger Property="IsSelected" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/><Setter TargetName="P" Property="Background" Value="{Card}"/></Trigger>
                  </ControlTemplate.Triggers>
                </ControlTemplate></Setter.Value></Setter>
              </Style>
            </ListBox.ItemContainerStyle>
            <ListBoxItem Content="Front"/><ListBoxItem Content="Inside left"/><ListBoxItem Content="Inside right"/><ListBoxItem Content="Back"/><ListBoxItem Content="Envelope"/>
          </ListBox>
        </DockPanel>
        <Border Style="{StaticResource Card}" Background="{Band}" Padding="18">
          <Viewbox Stretch="Uniform">
            <!-- A drawn shadow: a blur effect inside the Viewbox gets scaled up with it and can freeze the window on big screens. -->
            <Grid Margin="0,0,6,6">
              <Border Background="#14000000" CornerRadius="3" Margin="6,6,-6,-6"/>
              <Border Background="#10000000" CornerRadius="2" Margin="3,3,-3,-3"/>
              <Border BorderBrush="#33000000" BorderThickness="1" Background="White">
                <Border x:Name="CardHost"/>
              </Border>
            </Grid>
          </Viewbox>
        </Border>
      </DockPanel>

      <!-- Changing it -->
      <Border Grid.Column="2" Style="{StaticResource Card}">
        <ScrollViewer VerticalScrollBarVisibility="Auto" Padding="16,12,10,12">
          <StackPanel Margin="0,0,6,0">
            <TextBlock Text="Words" Style="{StaticResource Head}"/>
            <TextBlock Text="Click words on the card to change them; drag them to move them." Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,2,0,6"/>
            <DockPanel>
              <StackPanel DockPanel.Dock="Right" Margin="8,0,0,0">
                <Button x:Name="BtnAddWords" Content="Add words" Style="{StaticResource Small}" Margin="0,0,0,6"/>
                <Button x:Name="BtnRemoveWords" Content="Remove" Style="{StaticResource Small}" Margin="0"/>
              </StackPanel>
              <Border BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Height="76">
                <ListBox x:Name="LstWords" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                  <ListBox.ItemTemplate><DataTemplate><TextBlock Text="{Binding Name}" TextTrimming="CharacterEllipsis"/></DataTemplate></ListBox.ItemTemplate>
                </ListBox>
              </Border>
            </DockPanel>
            <StackPanel x:Name="WordsPanel" Visibility="Collapsed" Margin="0,8,0,0">
              <TextBox x:Name="TxtWords" Height="86" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6"/>
              <Grid Margin="0,8,0,0">
                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="8"/><ColumnDefinition Width="110"/></Grid.ColumnDefinitions>
                <ComboBox x:Name="CmbFont" Margin="0" IsEditable="False" MaxDropDownHeight="360"/>
                <ComboBox x:Name="CmbAlign" Grid.Column="2" Margin="0" SelectedIndex="1">
                  <ComboBoxItem Content="Left"/><ComboBoxItem Content="Centre"/><ComboBoxItem Content="Right"/>
                </ComboBox>
              </Grid>
              <DockPanel Margin="0,8,0,0">
                <TextBlock Text="Size" Foreground="{Soft}" Width="70" VerticalAlignment="Center"/>
                <TextBlock x:Name="TxtSizeValue" DockPanel.Dock="Right" Width="44" Foreground="{Soft}" TextAlignment="Right" VerticalAlignment="Center"/>
                <Slider x:Name="SldSize" Minimum="8" Maximum="96" SmallChange="1" LargeChange="4" IsSnapToTickEnabled="True" TickFrequency="1" VerticalAlignment="Center"/>
              </DockPanel>
              <DockPanel Margin="0,4,0,0">
                <TextBlock Text="Width" Foreground="{Soft}" Width="70" VerticalAlignment="Center"/>
                <Slider x:Name="SldWidth" Minimum="20" Maximum="225" VerticalAlignment="Center"/>
              </DockPanel>
              <StackPanel Orientation="Horizontal" Margin="0,2,0,0">
                <CheckBox x:Name="ChkBold" Content="Bold" Margin="0,6,18,0"/>
                <CheckBox x:Name="ChkItalic" Content="Italic" Margin="0,6,0,0"/>
              </StackPanel>
            </StackPanel>

            <TextBlock Text="Colours" Style="{StaticResource Head}" Margin="0,18,0,6"/>
            <DockPanel>
              <TextBlock x:Name="TxtColourFor" DockPanel.Dock="Right" Foreground="{Soft}" FontSize="12" VerticalAlignment="Center" Margin="8,0,0,0"/>
              <ComboBox x:Name="CmbColourFor" Margin="0" SelectedIndex="3">
                <ComboBoxItem Content="Background (top)"/><ComboBoxItem Content="Background (bottom)"/><ComboBoxItem Content="Pattern"/><ComboBoxItem Content="The words picked"/>
              </ComboBox>
            </DockPanel>
            <WrapPanel x:Name="Swatches" Margin="0,8,0,0"/>
            <StackPanel Orientation="Horizontal">
              <Button x:Name="BtnMoreColours" Content="More colours..." Style="{StaticResource Small}"/>
              <Button x:Name="BtnManyColours" Content="Pattern in many colours" Style="{StaticResource Small}" Margin="0"/>
            </StackPanel>

            <TextBlock Text="Pattern" Style="{StaticResource Head}" Margin="0,18,0,6"/>
            <DockPanel>
              <CheckBox x:Name="ChkCorner" DockPanel.Dock="Right" Content="Just a corner" Margin="10,0,0,0" VerticalAlignment="Center"/>
              <ComboBox x:Name="CmbPattern" Margin="0">
                <ComboBoxItem Content="None"/><ComboBoxItem Content="Balloons"/><ComboBoxItem Content="Stars"/><ComboBoxItem Content="Snowflakes"/><ComboBoxItem Content="Hearts"/><ComboBoxItem Content="Confetti"/>
              </ComboBox>
            </DockPanel>

            <TextBlock Text="Picture" Style="{StaticResource Head}" Margin="0,18,0,6"/>
            <WrapPanel>
              <Button x:Name="BtnAddPicture" Content="Add picture..." Style="{StaticResource Small}" Margin="0,0,6,6"/>
            </WrapPanel>
            <StackPanel x:Name="PicPanel" Visibility="Collapsed">
              <DockPanel>
                <TextBlock Text="Picture size" Foreground="{Soft}" Width="90" VerticalAlignment="Center"/>
                <Slider x:Name="SldPicture" Minimum="20" Maximum="229" VerticalAlignment="Center"/>
              </DockPanel>
              <WrapPanel Margin="0,6,0,0">
                <CheckBox x:Name="ChkFrame" Content="White frame" Margin="0,4,14,6"/>
                <Button x:Name="BtnFill" Content="Fill the page" Style="{StaticResource Small}" Margin="0,0,6,6"/>
                <Button x:Name="BtnRemovePicture" Content="Remove" Style="{StaticResource Small}" Margin="0,0,6,6"/>
              </WrapPanel>
            </StackPanel>
          </StackPanel>
        </ScrollViewer>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    Add-Type -AssemblyName ReachFramework, System.Printing
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1280, $area.Width * 0.74))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(820, $area.Height * 0.85))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 900 -and $ht -ge 500 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    $icon = Get-AssetImage 'Greeting-Card-Maker.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'CmbOccasion', 'BtnNew', 'BtnOpen', 'BtnSave', 'BtnSaveAs', 'BtnSavePicture', 'BtnPrintOutside', 'BtnPrintInside', 'BtnPrintEnvelope', 'ChkTurn',
                   'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'TxtPageSize', 'LstPages', 'CardHost', 'BtnAddWords', 'BtnRemoveWords', 'LstWords', 'WordsPanel', 'TxtWords',
                   'CmbFont', 'CmbAlign', 'SldSize', 'TxtSizeValue', 'SldWidth', 'ChkBold', 'ChkItalic', 'TxtColourFor', 'CmbColourFor', 'Swatches', 'BtnMoreColours',
                   'BtnManyColours', 'ChkCorner', 'CmbPattern', 'BtnAddPicture', 'PicPanel', 'SldPicture', 'ChkFrame', 'BtnFill', 'BtnRemovePicture') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Greeting-Card-Maker.png'
    $ui.ChkTurn.IsChecked = $script:Settings.TurnInside -eq 'True'

    # Fonts: handwriting-style ones first, then every font on this PC.
    $nice = 'Segoe Print', 'Segoe Script', 'Gabriola', 'Ink Free', 'Lucida Handwriting', 'Brush Script MT', 'Monotype Corsiva', 'Comic Sans MS', 'Georgia', 'Palatino Linotype', 'Segoe UI', 'Segoe UI Symbol'
    $installed = @([Windows.Media.Fonts]::SystemFontFamilies | ForEach-Object { $_.Source } | Sort-Object -Unique)
    foreach ($f in @($nice | Where-Object { $installed -contains $_ }) + @($installed | Where-Object { $nice -notcontains $_ })) { [void]$ui.CmbFont.Items.Add($f) }
    foreach ($hex in $script:Palette16) {
        $b = New-Object Windows.Controls.Button
        $b.Style = $window.FindResource('Swatch'); $b.Background = New-Object Windows.Media.SolidColorBrush (Get-Colour $hex); $b.Tag = $hex; $b.ToolTip = $hex
        $b.Add_Click({ Invoke-Safely { Set-Colour $this.Tag } })
        [void]$ui.Swatches.Children.Add($b)
    }

    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })

    $ui.BtnNew.Add_Click({ Invoke-Safely { New-CardFromOccasion } })
    $ui.BtnOpen.Add_Click({ Invoke-Safely { Open-Card } })
    $ui.BtnSave.Add_Click({ Invoke-Safely { [void](Save-Card) } })
    $ui.BtnSaveAs.Add_Click({ Invoke-Safely { [void](Save-Card -As) } })
    $ui.BtnSavePicture.Add_Click({ Invoke-Safely { Save-Picture } })
    $ui.BtnPrintOutside.Add_Click({ Invoke-Safely { Invoke-Print 'Outside' } })
    $ui.BtnPrintInside.Add_Click({ Invoke-Safely { Invoke-Print 'Inside' } })
    $ui.BtnPrintEnvelope.Add_Click({ Invoke-Safely { Invoke-Print 'Envelope' } })
    $ui.ChkTurn.Add_Click({ $script:Settings.TurnInside = [string][bool]$ui.ChkTurn.IsChecked; Save-AppSetting })

    $ui.LstPages.Add_SelectionChanged({
        if (-not $script:Card -or $ui.LstPages.SelectedIndex -lt 0) { return }
        $script:PageName = @($script:PageNames.Keys)[$ui.LstPages.SelectedIndex]; $script:Selected = $null
        Invoke-Safely { Show-Card }
    })
    $ui.LstWords.Add_SelectionChanged({ if ($script:Loading -or -not $ui.LstWords.SelectedItem) { return }; $script:Selected = $ui.LstWords.SelectedItem.Key; Invoke-Safely { Show-Card } })
    $ui.BtnAddWords.Add_Click({ Invoke-Safely { Add-Words } })
    $ui.BtnRemoveWords.Add_Click({ Invoke-Safely { Remove-Selected } })
    $ui.TxtWords.Add_TextChanged({ if (-not $script:Loading) { $w = Get-SelectedWords; if ($w -and $w.Text -ne $ui.TxtWords.Text) { $w.Text = $ui.TxtWords.Text; Set-Dirty; Invoke-Safely { Show-Card } } } })
    $ui.CmbFont.Add_SelectionChanged({ if ($ui.CmbFont.SelectedItem) { Invoke-Safely { Set-WordsProperty 'Font' ([string]$ui.CmbFont.SelectedItem) } } })
    $ui.CmbAlign.Add_SelectionChanged({ Invoke-Safely { Set-WordsProperty 'Align' (@('Left', 'Center', 'Right')[$ui.CmbAlign.SelectedIndex]) } })
    $ui.SldSize.Add_ValueChanged({ $ui.TxtSizeValue.Text = "$([int]$ui.SldSize.Value) pt"; Invoke-Safely { Set-WordsProperty 'Size' ([int]$ui.SldSize.Value) } })
    $ui.SldWidth.Add_ValueChanged({ Invoke-Safely { Set-WordsProperty 'W' ([Math]::Round($ui.SldWidth.Value, 1)) } })
    $ui.ChkBold.Add_Click({ Invoke-Safely { Set-WordsProperty 'Bold' ([bool]$ui.ChkBold.IsChecked) } })
    $ui.ChkItalic.Add_Click({ Invoke-Safely { Set-WordsProperty 'Italic' ([bool]$ui.ChkItalic.IsChecked) } })
    $ui.CmbColourFor.Add_SelectionChanged({ if ($script:Card -and -not $script:Loading) { Invoke-Safely { Show-Card } } })
    $ui.BtnMoreColours.Add_Click({ Invoke-Safely {
        $dlg = New-Object System.Windows.Forms.ColorDialog; $dlg.FullOpen = $true
        if ($dlg.ShowDialog() -eq 'OK') { Set-Colour ('#{0:X2}{1:X2}{2:X2}' -f $dlg.Color.R, $dlg.Color.G, $dlg.Color.B) } } })
    $ui.BtnManyColours.Add_Click({ Invoke-Safely { (Get-Page).PatternColour = ''; Set-Dirty; Show-Card } })
    $setPattern = { if ($script:Loading -or -not $script:Card) { return }; $p = [string]$ui.CmbPattern.SelectedItem.Content; (Get-Page).Pattern = if ($p -ne 'None' -and $ui.ChkCorner.IsChecked) { "$p corner" } else { $p }; Set-Dirty; Invoke-Safely { Show-Card } }
    $ui.CmbPattern.Add_SelectionChanged($setPattern)
    $ui.ChkCorner.Add_Click($setPattern)
    $ui.BtnAddPicture.Add_Click({ Invoke-Safely { Add-Picture } })
    $ui.SldPicture.Add_ValueChanged({ if (-not $script:Loading) { Invoke-Safely { Set-PictureSize $ui.SldPicture.Value } } })
    $ui.ChkFrame.Add_Click({ if ((Get-Page).Picture) { (Get-Page).Picture.Frame = [bool]$ui.ChkFrame.IsChecked; Set-Dirty; Invoke-Safely { Show-Card } } })
    $ui.BtnFill.Add_Click({ Invoke-Safely { Set-PictureFill } })
    $ui.BtnRemovePicture.Add_Click({ Invoke-Safely { $script:Selected = 'Picture'; Remove-Selected } })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Delete' -and -not ($e.OriginalSource -is [Windows.Controls.TextBox]) -and $script:Selected) { Invoke-Safely { Remove-Selected }; $e.Handled = $true } })

    $window.Add_ContentRendered({ Invoke-Safely { $script:Card = New-Card 'Birthday'; Show-Card; Update-Title; Set-Status 'Pick an occasion and press New card, or change this one: click the words, add a picture, then print.' } })
    $window.Add_Closing({ param($s, $e)
        if (-not (Confirm-Discard)) { $e.Cancel = $true; return }
        $b = $window.RestoreBounds
        if ($b.Width -gt 0 -and $b.Height -gt 0) {
            $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            Save-AppSetting
        }
    })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
