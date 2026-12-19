; AHK-Trumpet - Windows 10 style flyout: default device + master volume, and each app's
; output device and volume. Left-click the tray icon to open it; right-click for Reload / Exit.
; Uses the same (undocumented) Windows interfaces EarTrumpet uses. Requires AutoHotkey v2.
#Requires AutoHotkey v2.0 64-bit   ; (64-bit: Windows' change notifications below need it)
#SingleInstance Force
Persistent
DetectHiddenWindows(true)

; Run as administrator. Windows doesn't let a normal program
; see the mouse wheel while a program running as administrator (e.g. thinkorswim) is the active
; window, so scrolling on the tray icon would do nothing then. If you say No to the UAC prompt,
; the script just carries on without admin rights. Set this to false if you don't need that:
; everything else works without admin (scanning / resetting audio devices then asks for it just for itself).
global RUN_AS_ADMIN := true
if RUN_AS_ADMIN && !A_IsAdmin && !InStr(DllCall("GetCommandLineW", "Str"), " /restart") {
    try {
        Run('*RunAs "' A_AhkPath '" /restart "' A_ScriptFullPath '"')
        ExitApp()
    }
}

A_IconTip := "AHK-Trumpet"

; ---------- Look (Windows 10 dark flyout) ----------
; AutoHotkey variable names ignore case, so these all end in _CLR etc. to stay clear of
; local variables like "track" or "fill" inside functions.
; Panel background (only when Settings > Personalization > Colors > Transparency effects is on):
;   "none"    solid dark panel
;   "blur"    plain see-through blur, the Windows 7 / early Windows 10 kind. Light on the GPU, but Windows
;             can leave it showing a frozen image (e.g. after the monitor sleeps) until windows are minimized.
;   "acrylic" blur plus grain, like Windows' own flyouts (Windows 10 1803+). Keeps updating.
global BACKDROP := "acrylic"
global USE_ACRYLIC := BACKDROP != "none" && TransparencyOn()
; The tint over the blur: strength 0-255 (99 = 60%; 80 = 50%, CC = 80%, E6 = 90% is nearly solid) and colour.
global TINT_STRENGTH := 0x99
global TINT_CLR := "262829"                               ; RRGGBB, like Windows' own flyout
global ACRYLIC_TINT := TINT_STRENGTH << 24 | Integer("0x" SubStr(TINT_CLR, 5, 2) SubStr(TINT_CLR, 3, 2) SubStr(TINT_CLR, 1, 2))   ; AABBGGRR
global POP_BLUR := true                                   ; blur the scroll pop-up too (false = solid)
global FONT_Q := ""                                       ; ClearType Segoe UI, like Windows ("q4 " = plain smoothing)
global BG_CLR := USE_ACRYLIC ? "000000" : "1F1F1F"        ; on blur, black = see-through
global ACCENT_BORDER := true                              ; 1px border in the accent colour (false = Windows' grey)
; On blur, Windows adds whatever the panel draws on top of the blurred background instead of
; covering it, which washes every colour out. So the colours are drawn darker by what the
; background adds (BLUR_BASE, worked out from the tint), and come out close to the real ones.
; The stronger the tint, the less a light wallpaper can shift them.
global WALL_GREY := 40                                    ; brightness of your blurred wallpaper (for the colour fix)
global BLUR_BASE := BlurBase()
; Colours (RRGGBB). The accent ones are re-read whenever Windows' accent colour changes.
global TEXT_CLR := "FFFFFF", TEXT2_CLR := "", LINE_CLR := "", HOVER_CLR := "", TRACK_CLR := "", TRACK_HOVER_CLR := ""
global THUMB_HOVER_CLR := "", ACCENT_CLR := "", THUMB_CLR := "", BORDER_CLR := "", BORDER_RAW := "", SEL_CLR := ""
global bmpCache := Map(), bmpRetired := Map()   ; see RetireBitmaps
global TASKBAR_LIGHT := 0                ; is the taskbar light? (read with the colours)
global POP_BG := "", POP_TRACK_CLR := "", POP_FILL_CLR := "", POP_THUMB_CLR := "", POP_BORDER_CLR := ""
LoadColors()
global FLY_W := 380                                       ; flyout width
global POP_FADE_MS := 500                                 ; ms the scroll pop-up takes to fade out
global POP_LEAVE_DELAY := 500                             ; ms the scroll pop-up waits after the mouse leaves before fading
; Optional: use Windows' own volume icons for the tray instead of drawing them. Open IconPicker,
; choose SndVolSSO.dll, find the muted / 1-wave / 2-wave / 3-wave speakers and put their numbers
; here, e.g. Map("mute", 120, "1", 121, "2", 122, "3", 123). Leave it empty to draw the icon.
global TRAY_ICON_FILE := A_WinDir "\System32\SndVolSSO.dll"
global TRAY_ICON_NUMS := Map()
global TRAY_ICON_BOOST := 1.6             ; brightens the drawn tray icon's soft edges (1 = none; Windows' text is ~1.4-2)
global ICON_FONT := "Segoe MDL2 Assets"   ; Windows 10 icon font
global KEEP_TRAY_RIGHT := true            ; move this script's tray icon to the right end (next to the clock)

global flyout := 0, sliders := [], hovers := Map(), hoveredId := 0, hoveredGrp := 0, hoverSliderIdx := 0
global exiting := false
global devListOpen := false              ; the panel is showing the "Select playback device" list
global devView := 0                      ; the panel's two views: which controls belong to each, and the heights
global tipBlocked := false               ; tray tooltip held back after a click on the icon
global clickables := Map(), pressedCtl := 0, iconTipGui := 0, iconTipText := ""
global dragging := false                 ; a slider (panel or pop-up) is being dragged
global rebuildAfterDrag := false         ; the panel needs rebuilding once the drag ends
global master := 0, lastHide := 0, flyoutShown := 0, menuOpen := false, menuClosed := 0, liveTipText := "", liveTipGui := 0
global DEBUG_LOG := false                 ; true: writes AHK-Trumpet.log next to the script (for tracking down problems)
global trayRect := 0                     ; the tray icon's position, remembered while the mouse is over it
global trayV4 := false, volPop := 0, audioNotify := 0, wheelOn := false, tipPending := false
global TIP_DELAY := DllCall("GetDoubleClickTime")   ; ms before the tray tooltip shows: Windows uses this same value (500 by default)

EnableDarkMenus()
BuildTrayMenu()
UpdateTray()
; Let Windows tell us when the volume, mute or default device changes (nothing runs while idle).
; If that can't be set up, fall back to checking 4 times a second plus watching the volume keys.
if !StartAudioNotifications() {
    SetTimer(UpdateTray, 250)
    for k in ["~Volume_Mute", "~Volume_Up", "~Volume_Down"]
        Hotkey(k, VolumeKeyPressed)
}
OnMessage(0x404, OnTrayIcon)             ; tray icon clicks
SetTimer(UseOwnTrayTooltip, -500)        ; once the tray icon exists
if KEEP_TRAY_RIGHT
    SetTimer(MoveTrayIconRight, -1500)
OnMessage(DllCall("RegisterWindowMessage", "Str", "TaskbarCreated", "UInt")
    , OnTaskbarCreated)
; Running as admin, Windows blocks messages from normal programs unless they're let through:
; Explorer restarting, and Settings announcing a new accent colour.
for msg in [DllCall("RegisterWindowMessage", "Str", "TaskbarCreated", "UInt"), 0x1A, 0x320]
    DllCall("ChangeWindowMessageFilterEx", "Ptr", A_ScriptHwnd, "UInt", msg, "UInt", 1, "Ptr", 0)

; Explorer restarted: AutoHotkey re-adds the icon, so redo the tooltip setting and position.
; (Returns nothing, so AutoHotkey still gets the message and re-adds the icon.)
OnTaskbarCreated(*) {
    SetTimer(UseOwnTrayTooltip, -1500)
    if KEEP_TRAY_RIGHT
        SetTimer(MoveTrayIconRight, -2500)
}
OnMessage(0x6, OnActivate)               ; WM_ACTIVATE: close when you click elsewhere
OnExit(CleanUpOnExit)
OnError(QuietWhileExiting)
OnMessage(0x320, OnAccentChange)          ; WM_DWMCOLORIZATIONCOLORCHANGED: accent colour changed
OnMessage(0x1A, OnAccentChange)           ; WM_SETTINGCHANGE "ImmersiveColorSet": same, from Settings
OnMessage(0x85, PaintBorder)              ; WM_NCPAINT: accent-coloured panel border
OnMessage(0x86, PaintBorder)              ; WM_NCACTIVATE repaints it too
OnMessage(0x201, OnLButtonDown)          ; WM_LBUTTONDOWN: sliders, and pressing icons / labels
OnMessage(0x203, OnLButtonDown)          ; WM_LBUTTONDBLCLK: a quick second click counts as a click too
OnMessage(0x202, OnLButtonUp)            ; WM_LBUTTONUP: icons / labels act when you let go
OnMessage(0x20A, OnMouseWheel)           ; WM_MOUSEWHEEL: scroll to change volume
OnMessage(0x215, OnCaptureChanged)       ; WM_CAPTURECHANGED: a press on an icon / label was cut short

; Scroll over the tray icon to change the main volume. These are switched on only while the
; mouse is over the icon (see EnableTrayWheel), so no mouse hook runs the rest of the time.
; They have no "is the mouse over the icon?" condition and let the scroll through (~): the
; hook then never waits on the script. (If it waited while the script was stuck on a busy
; Explorer, e.g. just after minimizing a window, Windows would quietly remove the hook.)
; TrayScroll checks the position itself, a moment later.
Hotkey("~WheelUp", (*) => TrayScroll(2), "Off")
Hotkey("~WheelDown", (*) => TrayScroll(-2), "Off")

; Fallback only (if Windows' change notifications couldn't be set up): volume keys.
; The key reaches this script a moment before Windows applies it, so check a few times;
; the icon is only redrawn when something actually changed.
VolumeKeyPressed(*) {
    for ms in [15, 40, 100]
        SetTimer(RefreshVolume.Bind(), -ms)
}

OnTrayIcon(wParam, lParam, *) {
    global tipPending, tipBlocked
    static lastTip := 0
    ev := lParam & 0xFFFF
    if (ev != 0x200 || !wheelOn)
        if DEBUG_LOG
            Log("tray event " Format("0x{:X}", ev) (ev = 0x200 ? " (mouse over icon, wheel was off)" : ""))
    if (ev = 0x201 || ev = 0x204) {      ; a button pressed on the icon: the tooltip goes at once,
        tipBlocked := true               ; and stays away until the mouse leaves the icon (like Windows)
        tipPending := false
        SetTimer(HoverTip, 0)
        HideLiveTip()
    }
    switch ev {             ; the event (in the low word once UseOwnTrayTooltip has run)
    case 0x202:                          ; left button up: open / close the flyout
        SetTimer(ToggleFlyout, -1)
        return 1
    case 0x7B:                           ; WM_CONTEXTMENU: right-click menu
        SetTimer(() => A_TrayMenu.Show(), -1)
        return 1
    case 0x205:                          ; right button up: the menu comes from WM_CONTEXTMENU instead
        if trayV4
            return 1
    case 0x406:                          ; NIN_POPUPOPEN: Windows says its tooltip would show now. That's
        EnableTrayWheel()                ; at once when another tray tooltip is already up, so show ours
        if !liveTipText {                ; then too, instead of waiting out the delay below
            tipPending := true           ; (so the next mouse move doesn't restart the delay)
            SetTimer(HoverTip, -1)
        }
        return 1
    case 0x407:                          ; NIN_POPUPCLOSE: not used, the script times the tooltip itself
        return 1
    case 0x200:                          ; mouse over the icon
        EnableTrayWheel()
        if (A_TickCount - lastTip > 1000) {
            lastTip := A_TickCount
            SetTimer(UpdateTray, -1)     ; refresh the tooltip text
        }
        if (!liveTipText && !tipPending) {   ; not showing yet: start the delay once, when the mouse arrives
            tipPending := true
            ; Another icon's tooltip still up (moving along the tray): no delay, like Windows.
            SetTimer(HoverTip, ShellTipShowing() ? -1 : -TIP_DELAY)
        }
    }
}

; Turn the tray scroll hotkeys on while the mouse is over the icon, and off again
; (removing the mouse hook) once it leaves.
EnableTrayWheel() {
    global wheelOn, trayRect
    if wheelOn
        return
    MouseOverTrayIcon()                  ; remember where the icon is
    Hotkey("~WheelUp", "On"), Hotkey("~WheelDown", "On")
    if DEBUG_LOG
        Log("wheel ON   icon " RectText(trayRect) "  mouse " MouseText() "  active: " ActiveText())
    wheelOn := true
    SetTimer(WatchTrayWheel, 100)
}

WatchTrayWheel() {
    global wheelOn, trayRect, tipBlocked
    if MouseOverTrayIcon()               ; (also refreshes the remembered position, not in the hotkey check)
        return
    Hotkey("~WheelUp", "Off"), Hotkey("~WheelDown", "Off")   ; also removes the mouse hook
    tipBlocked := false                  ; the mouse has left the icon: tooltips allowed again
    if DEBUG_LOG
        Log("wheel OFF  icon " RectText(trayRect) "  mouse " MouseText())
    wheelOn := false
    SetTimer(WatchTrayWheel, 0)
}

HoverTip() {
    global tipPending := false
    if tipBlocked
        return
    if (liveTipText || !MouseOverTrayIcon())
        return
    if FlyoutVisible()   ; no tooltip while the flyout is open
        return
    if PopupVisible()                    ; or while the scroll pop-up is up
        return
    UpdateTray()
    ShowLiveTip()
}

; Tell Windows this script draws its own tray tooltip (NOTIFYICON_VERSION_4 without NIF_SHOWTIP).
; Windows then never shows its own tooltip, so there's only ever one, and ours can update live.
UseOwnTrayTooltip() {
    global trayV4
    size := A_PtrSize = 8 ? 976 : 956                      ; NOTIFYICONDATAW
    nid := Buffer(size, 0)
    NumPut("UInt", size, nid, 0)
    NumPut("Ptr", A_ScriptHwnd, nid, A_PtrSize)
    NumPut("UInt", 1028, nid, A_PtrSize * 2)               ; AutoHotkey's tray icon ID
    NumPut("UInt", 4, nid, A_PtrSize = 8 ? 816 : 800)      ; uVersion = 4
    trayV4 := DllCall("shell32\Shell_NotifyIconW", "UInt", 4, "Ptr", nid, "Int") != 0   ; NIM_SETVERSION
}

; Tray icon + tooltip like Windows' own: a white speaker whose waves follow the volume,
; and "Speakers: 23%" (or "Speakers: Muted"). Only touches the tray when something changed.
UpdateTray() {
    static lastTip := "", lastGlyph := ""
    static devId := "", devVol := 0, devShort := ""     ; reused while the default device stays the same
    static names := Map(Chr(0xE74F), "mute", Chr(0xE993), "1", Chr(0xE994), "2", Chr(0xE995), "3")   ; icon -> TRAY_ICON_NUMS key
    Loop 2 {                                            ; (a second go, freshly connected, if a kept one failed)
        try {
            dev := GetDefaultDevice()
            id := DeviceId(dev)
            if (id != devId)
                devVol := EndpointVolume(dev), devShort := DeviceName(dev, 2), devId := id
            ComCall(15, devVol, "Int*", &muted := 0)
            v := GetMasterVolume(devVol)
            tip := devShort ": " (muted ? "Muted" : v "%")
            glyph := VolGlyph(v, muted)
            break
        } catch {
            stale := (devId != "")                      ; e.g. audio service restarted: the old connection is dead
            devId := ""
            tip := "AHK-Trumpet: no output device"
            glyph := VolGlyph(0, 1)
            if !stale                                   ; nothing kept to blame: no point trying again
                break
        }
    }
    if (tip != lastTip)
        A_IconTip := lastTip := tip
    light := TASKBAR_LIGHT                         ; (re-read with the colours when the theme changes)
    if (glyph light != lastGlyph) {                ; new icon, or the taskbar went light / dark
        key := names[glyph]
        if TRAY_ICON_NUMS.Has(key)               ; Windows' own icon, if you've filled in the numbers
            TraySetIcon(TRAY_ICON_FILE, TRAY_ICON_NUMS[key])
        else
            TraySetIcon("HICON:*" TrayGlyphIcon(glyph, light))   ; * = reuse our cached icon, don't let AutoHotkey free it
        lastGlyph := glyph light
    }
}

; Speaker icon for a volume level, using the thresholds Windows 10's tray icon uses.
VolGlyph(v, muted) => Chr((muted || v = 0) ? 0xE74F : v < 33 ? 0xE993 : v < 70 ? 0xE994 : 0xE995)

; The four tray icons are drawn once and kept, so switching between them is instant.
; (Redrawn if the taskbar switches between light and dark.)
TrayGlyphIcon(glyph, light) {
    static cache := Map(), cacheTheme := -1, retired := Map()
    if (light != cacheTheme) {
        ; Free the icons from two switches ago (by now surely unused), set aside the current ones.
        for , h in retired
            DllCall("DestroyIcon", "Ptr", h)
        retired := cache, cache := Map(), cacheTheme := light
    }
    if !cache.Has(glyph)
        cache[glyph] := GlyphIcon(glyph, VolBack(glyph), light)
    return cache[glyph]
}

; Is the taskbar light? (Settings > Colors > "Choose your default Windows mode")
TaskbarLight() {
    try return RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "SystemUsesLightTheme")
    return 0
}

; The grey "unused" waves drawn behind 1- and 2-wave speakers (none for 3 waves or the X).
VolBack(ch) => (ch = Chr(0xE993) || ch = Chr(0xE994)) ? Chr(0xE995) : ""

; Draw an icon-font character into a tray-sized icon: white on a dark taskbar, black on a light one.
; "back" is drawn first in grey: the waves for the volume Windows isn't using.
; It's drawn 4x larger, then shrunk. While shrinking, it's nudged by the quarter-pixel that lands the
; icon's thin lines exactly on whole pixels, like Windows' own icon, so they come out crisp and at
; full brightness instead of smeared across two half-bright pixels. Brightness becomes opacity.
GlyphIcon(ch, back, light) {
    static shift := 0
    size := DllCall("GetSystemMetrics", "Int", 49)            ; SM_CXSMICON (16 at 100% scaling)
    rgb := light ? 0x000000 : 0xFFFFFF
    if !shift
        shift := SharpestShift(size)

    big := BigGlyph(size, ch, back)
    bi := Buffer(40, 0)                                       ; BITMAPINFOHEADER, 32-bit top-down
    NumPut("UInt", 40, "Int", size, "Int", -size, "UShort", 1, "UShort", 32, bi)
    hbm := DllCall("CreateDIBSection", "Ptr", 0, "Ptr", bi, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    ; Partly covered pixels are brightened (TRAY_ICON_BOOST), as Windows does for text: plain averaging
    ; leaves curves and thin edges greyer than Windows' own icon. The speaker is in the green channel,
    ; the grey "unused" waves in the red one, so each is boosted by itself and the waves stay 40%.
    static lut := []
    if !lut.Length {
        Loop 256
            lut.Push(255 * ((A_Index - 1) / 255) ** (1 / TRAY_ICON_BOOST))
    }
    Loop size {
        y := A_Index - 1
        Loop size {
            x := A_Index - 1, sx := x * 4 + shift.x, sy := y * 4 + shift.y
            a := Min(255, Round(lut[BoxAverage(big, sx, sy, 1) + 1] + 0.4 * lut[BoxAverage(big, sx, sy, 2) + 1]))
            NumPut("UInt", (a << 24) | rgb, bits, (y * size + x) * 4)
        }
    }
    DllCall("DeleteObject", "Ptr", big.hbm)

    mask := DllCall("CreateBitmap", "Int", size, "Int", size, "UInt", 1, "UInt", 1, "Ptr", 0, "Ptr")
    ii := Buffer(A_PtrSize = 8 ? 32 : 20, 0)                 ; ICONINFO
    NumPut("Int", 1, ii, 0)
    NumPut("Ptr", mask, ii, A_PtrSize = 8 ? 16 : 12), NumPut("Ptr", hbm, ii, A_PtrSize = 8 ? 24 : 16)
    hIcon := DllCall("CreateIconIndirect", "Ptr", ii, "Ptr")
    DllCall("DeleteObject", "Ptr", mask), DllCall("DeleteObject", "Ptr", hbm)
    return hIcon
}

; The icon character drawn 4x size into a bitmap with a little spare room: the character in green,
; "back" in red (each channel then says how much of a pixel that part covers).
BigGlyph(size, ch, back) {
    n := size * 4 + 4
    bi := Buffer(40, 0)
    NumPut("UInt", 40, "Int", n, "Int", -n, "UShort", 1, "UShort", 32, bi)
    hdc := DllCall("CreateCompatibleDC", "Ptr", 0, "Ptr")
    hbm := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    oldBm := DllCall("SelectObject", "Ptr", hdc, "Ptr", hbm, "Ptr")
    font := DllCall("CreateFont", "Int", -size * 4, "Int", 0, "Int", 0, "Int", 0, "Int", 400, "UInt", 0, "UInt", 0, "UInt", 0
        , "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 3, "UInt", 0, "Str", ICON_FONT, "Ptr")   ; 3 = hard edges: the shrink smooths them
    oldFont := DllCall("SelectObject", "Ptr", hdc, "Ptr", font, "Ptr")
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    rc := Buffer(16, 0)
    NumPut("Int", size * 4, rc, 8), NumPut("Int", size * 4, rc, 12)
    if (back != "") {
        DllCall("SetTextColor", "Ptr", hdc, "UInt", 0x0000FF)                          ; red: the grey waves
        DllCall("DrawText", "Ptr", hdc, "Str", back, "Int", -1, "Ptr", rc, "UInt", 0x25)
    }
    DllCall("SetTextColor", "Ptr", hdc, "UInt", 0x00FF00)                              ; green: the speaker (covers the red)
    DllCall("DrawText", "Ptr", hdc, "Str", ch, "Int", -1, "Ptr", rc, "UInt", 0x25)   ; centred, single line
    DllCall("GdiFlush")
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont), DllCall("DeleteObject", "Ptr", font)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldBm), DllCall("DeleteDC", "Ptr", hdc)
    return {hbm: hbm, bits: bits, n: n}
}

; Average (0-255) of one colour channel over the 4x4 block at (sx, sy) of a BigGlyph: one pixel of
; the small icon. Channel 1 = green (the character), 2 = red (the grey "back" character).
BoxAverage(big, sx, sy, ch := 1) {
    sum := 0
    Loop 4 {
        row := big.bits + ((sy + A_Index - 1) * big.n + sx) * 4 + ch   ; bytes are blue, green, red, (unused)
        sum += NumGet(row, 0, "UChar") + NumGet(row, 4, "UChar") + NumGet(row, 8, "UChar") + NumGet(row, 12, "UChar")
    }
    return sum >> 4
}

; Try the 16 quarter-pixel nudges on the full speaker and keep the one whose pixels are most fully
; on or off (sum of squared opacity is highest when lines sit on whole pixels). Done once.
SharpestShift(size) {
    big := BigGlyph(size, Chr(0xE995), "")
    best := {x: 0, y: 0}, bestScore := -1
    Loop 4 {
        oy := A_Index - 1
        Loop 4 {
            ox := A_Index - 1, score := 0
            Loop size {
                y := A_Index - 1
                Loop size {
                    a := BoxAverage(big, (A_Index - 1) * 4 + ox, y * 4 + oy)
                    score += a * a
                }
            }
            if (score > bestScore)
                bestScore := score, best := {x: ox, y: oy}
        }
    }
    DllCall("DeleteObject", "Ptr", big.hbm)
    return best
}


ToggleFlyout() {
    HideVolumePopup()                    ; the panel replaces the scroll pop-up straight away
    if FlyoutVisible() {
        HideFlyout()
        return
    }
    if (A_TickCount - lastHide < 400) {  ; the click that just closed it shouldn't reopen it
        Log("tray click ignored: the panel closed " (A_TickCount - lastHide) " ms ago")
        return
    }
    OpenFlyout()
}

OpenFlyout() {
    global rebuildAfterDrag
    if dragging {                        ; not under a slider you're dragging: once you let go
        rebuildAfterDrag := true
        return
    }
    try ShowFlyout()
    catch as e
        MsgBox("AHK-Trumpet error:`n" e.Message "`n`nSpecifically: " e.Extra "`nIn: " e.What "  (line " e.Line ")", "AHK-Trumpet", "Icon!")
}

HideFlyout() {
    global lastHide, devListOpen, pressedCtl
    if flyout
        flyout.Hide()
    devListOpen := false                 ; next time it opens on the volume view
    pressedCtl := 0
    IconTip("")
    lastHide := A_TickCount
}

OnActivate(wParam, lParam, msg, hwnd) {
    if !(flyout && hwnd = flyout.Hwnd && (wParam & 0xFFFF) = 0 && !menuOpen && A_TickCount - menuClosed > 300)
        return
    if (A_TickCount - flyoutShown < 1000)    ; just opened: maybe only the taskbar finishing your click
        SetTimer(RefocusFlyout, -1)
    else
        HideFlyout()
}

; The panel lost the focus right after opening. If the taskbar took it (still handling the click on
; the tray icon), take it back instead of closing as though you'd clicked elsewhere.
RefocusFlyout() {
    if !FlyoutVisible()
        return
    fg := DllCall("GetForegroundWindow", "Ptr"), cls := ""
    try cls := WinGetClass(fg)
    Log("panel lost the focus just after opening, to " (cls = "" ? "nothing" : cls))
    if (fg = flyout.Hwnd)
        return
    if (!fg || cls ~= "^(Shell_TrayWnd|Shell_SecondaryTrayWnd|NotifyIconOverflowWindow)$")
        WinActivate(flyout.Hwnd)
    else
        HideFlyout()
}

; ---------- Flyout ----------

ShowFlyout() {
    global flyout, flyoutShown, sliders, hovers, hoveredId, hoveredGrp, hoverSliderIdx, master, devView, devListOpen, clickables
    if flyout {
        old := flyout, flyout := 0       ; so closing the old one doesn't trigger the auto-hide
        old.Destroy()
    }
    sliders := [], hovers := Map(), hoveredId := 0, hoveredGrp := 0, hoverSliderIdx := 0, master := 0, clickables := Map()

    devices := GetRenderDevices()
    apps := GetAudioApps(devices)
    def := 0, defId := "", defName := ""
    try {
        def := GetDefaultDevice()
        defId := DeviceId(def), defName := DeviceName(def)
    }

    g := Gui("-Caption +ToolWindow +AlwaysOnTop +Border +E0x02000000")   ; E0x02000000: paint off-screen first (no flicker)
    g.BackColor := BG_CLR
    if USE_ACRYLIC
        EnableAcrylic(g.Hwnd)
    g.MarginX := 0, g.MarginY := 0
    g.OnEvent("Escape", (*) => HideFlyout())

    ; --- Apps (none playing: the panel is just the main volume) ---
    y := apps.Count ? 12 : 0
    for app in NewestFirst(apps) {                  ; the app that started most recently on top
        s := AddAppRow(g, y, app, devices, defId, defName)
        s.top := y - 6, s.bottom := y + 80          ; scroll anywhere on the row to change its volume
        y += 86
    }

    if apps.Count {                                 ; divider between the apps and the main volume
        g.Add("Text", "x0 y" y " w" FLY_W " h1 Background" LINE_CLR)
        y += 1
    }
    top := y
    ; --- Normal view: default device header (click for the device list) + main volume ---
    g.SetFont(FONT_Q "s11 w400 c" TEXT_CLR, "Segoe UI")       ; 15px, like Windows' flyout header
    hdr := g.Add("Text", "x0 y" (top + 4) " w" (FLY_W - 40) " h36 +0x200 +0x80 +0x4000", "    " (defName != "" ? defName : "No output device"))
    g.SetFont(FONT_Q "s8 w700 c" TEXT_CLR, ICON_FONT)        ; w700: thicker, like Windows' chevrons
    chev := g.Add("Text", "x" (FLY_W - 40) " y" (top + 4) " w40 h36 +0x200 Center", Chr(0xE70E))   ; chevron up: the list opens upward
    for c in [hdr, chev]
        ClickOnRelease(c, ToggleDeviceList)
    AddHover([HoverItem(hdr, "s11 w400", "Segoe UI", TEXT_CLR), HoverItem(chev, "s8 w700", ICON_FONT, TEXT_CLR)])
    normalCtrls := [hdr, chev]

    y := top + 44
    if def {
        ev := EndpointVolume(def)
        glyph := AddSpeaker(g, 8, y, ToggleMute)
        s := AddSlider(g, 56, y + 18, FLY_W - 56 - 64, GetMasterVolume(ev), MasterChanged, true)
        s.top := top, s.bottom := y + 46, s.adjust := AdjustMaster, s.ding := true   ; plays the Windows "ding"
        master := {vol: ev, glyph: glyph, slider: s, id: defId}
        UpdateMaster()
        normalCtrls.Push(glyph.pic, s.track, s.fill, s.thumb, s.pct)
    }
    closedH := y + 46 + 6

    ; --- Device list view (hidden until the header is clicked): built now, so switching is instant ---
    g.SetFont(FONT_Q "s11 w400 c" TEXT_CLR, "Segoe UI Semibold")   ; Windows' semibold face (w600 on "Segoe UI" falls back to a fake bold)
    lhdr := g.Add("Text", "Hidden x0 y" (top + 4) " w" (FLY_W - 40) " h44 +0x200 +0x80 +0x4000", "    Select playback device")
    g.SetFont(FONT_Q "s8 w700 c" TEXT_CLR, ICON_FONT)
    lchev := g.Add("Text", "Hidden x" (FLY_W - 40) " y" (top + 4) " w40 h44 +0x200 Center", Chr(0xE70D))   ; chevron down: close the list
    for c in [lhdr, lchev]
        ClickOnRelease(c, ToggleDeviceList)
    AddHover([HoverItem(lhdr, "s11 w400", "Segoe UI Semibold", TEXT_CLR), HoverItem(lchev, "s8 w700", ICON_FONT, TEXT_CLR)])
    listCtrls := [lhdr, lchev]
    y := top + 52
    g.SetFont(FONT_Q "s11 w400 c" TEXT_CLR, "Segoe UI")
    for d in devices {
        isDef := (d.id = defId)
        row := g.Add("Text", "Hidden x0 y" y " w" FLY_W " h40 +0x200 +0x80 +0x4000" (isDef ? " Background" SEL_CLR : ""), "    " d.name)
        ClickOnRelease(row, PickListDevice.Bind(d.id))
        if !isDef                                   ; the highlighted one keeps its colour
            AddHover([HoverItem(row, "s11 w400", "Segoe UI", TEXT_CLR)])
        listCtrls.Push(row)
        y += 40
    }
    openH := y + 6

    flyout := g
    devListOpen := false
    g.Show("Hide w" FLY_W " h" closedH)
    WinGetPos(, , &w, &h, g.Hwnd)
    devView := {normal: normalCtrls, list: listCtrls, ids: DeviceIdList(devices), outerClosed: h
        , outerOpen: h + Round((openH - closedH) * A_ScreenDPI / 96)}
    MonitorGetWorkArea(MonitorGetPrimary(), , , &right, &bottom)
    flyoutShown := A_TickCount
    g.Show("x" (right - w) " y" (bottom - h))   ; dock above the tray, like Windows' own flyouts
    WinActivate(g.Hwnd)
    SetTimer(CheckHover, 30)
}

AddAppRow(g, y, app, devices, defId, defName) {
    ; App icon + name
    try g.Add("Picture", "x16 y" (y + 4) " w32 h32 Icon1", app.path)
    catch
        g.Add("Picture", "x16 y" (y + 4) " w32 h32 Icon1", A_WinDir "\System32\SndVol.exe")
    g.SetFont(FONT_Q "s11 w400 c" TEXT_CLR, "Segoe UI")
    g.Add("Text", "x60 y" y " w" (FLY_W - 76) " r1 +0x80 +0x4000", app.name)   ; no "&" prefix, "..." if too long

    ; Device picker: a clickable label that opens a menu
    ; ids[1] = "" means "follow the Windows default device"
    row := {app: app, ids: [""], sel: 1
        , names: ["Default device"]                                     ; menu text
        , labels: [(defName != "" ? defName : "Default device") " (default)"]}   ; row text
    for d in devices {
        row.ids.Push(d.id)
        row.names.Push(d.name (d.id = defId ? "  (default)" : ""))
        row.labels.Push(d.name)
    }
    current := GetAppDevice(app.pids[1])
    if (current != "")
        for i, id in row.ids
            if (i > 1 && InStr(current, id))
                row.sel := i
    g.SetFont(FONT_Q "s9 w400 c" TEXT2_CLR, "Segoe UI")
    row.label := g.Add("Text", "x54 y" (y + 22) " w" (FLY_W - 70) " h24 +0x200 +0x80 +0x4000", DevLabel(row.labels[row.sel]))
    ClickOnRelease(row.label, DeviceMenu.Bind(row))
    AddHover([HoverItem(row.label, "s9", "Segoe UI", TEXT2_CLR)])

    ; Speaker icon (click to mute) + volume slider, laid out like the main volume
    row.glyph := AddSpeaker(g, 8, y + 44, ToggleAppMute.Bind(row))
    row.slider := AddSlider(g, 56, y + 62, FLY_W - 56 - 64, 0, AppChanged.Bind(row))
    row.slider.adjust := AdjustApp.Bind(row)
    UpdateAppRow(row)
    return row.slider
}

; ---------- Per-app volume / mute ----------

AppMuted(app) => AppAsk(app, 6, "Int")                   ; ISimpleAudioVolume::GetMute

; Ask the app's first session that answers (one that's playing, if any; see GetAudioApps).
AppAsk(app, method, type) {
    for vol in app.vols
        try {
            ComCall(method, vol, type "*", &x := 0)
            return x
        }
    throw Error("None of the app's sessions answered")
}

SetAppMute(app, m) {
    for vol in app.vols                  ; (each on its own: one session that has ended doesn't stop the rest)
        try ComCall(5, vol, "Int", m, "Ptr", 0)               ; ISimpleAudioVolume::SetMute
}

; Show the app's real volume, or 0 while muted, and the matching speaker icon.
UpdateAppRow(row) {
    muted := 0, v := 100
    try muted := AppMuted(row.app)
    try v := muted ? 0 : Round(GetAppVolume(row.app) * 100)
    SetSlider(row.slider, v)
    SetSpeaker(row.glyph, v, muted)
}

AppChanged(row, v) {                     ; slider dragged: unmute and set the volume
    try {
        if AppMuted(row.app)
            SetAppMute(row.app, 0)
    }
    try SetAppVolume(row.app, v / 100)
    SetSpeaker(row.glyph, v, 0)
}

AdjustApp(row, step) {                   ; scroll wheel
    v := Min(Max(Round(GetAppVolume(row.app) * 100) + step, 0), 100)
    SetSlider(row.slider, v)
    AppChanged(row, v)
}

ToggleAppMute(row, *) {
    try SetAppMute(row.app, !AppMuted(row.app))
    UpdateAppRow(row)
}

DevLabel(name) => "  " name "  ▾"

; ---------- Menus ----------

; Right-click tray menu (like the Windows volume icon's menu).
BuildTrayMenu() {
    t := A_TrayMenu
    t.Delete()
    t.Add("Open Volume mixer", (*) => Run("sndvol.exe"))
    t.Add("Open Sound settings", (*) => Run("ms-settings:sound"))
    t.Add("Sounds", (*) => Run("rundll32.exe shell32.dll,Control_RunDLL mmsys.cpl,,0"))   ; Playback tab
    t.Add()
    t.Add("Scan for audio devices", (*) => ScanAudioDevices())    ; gentle: nothing disconnects
    t.Add("Reset audio devices", (*) => ResetAudioDevices())      ; heavy: sound cuts out, apps reconnect
    t.Add()
    t.Add("Reload", (*) => Reload())
    t.Add("Exit", (*) => ExitApp())
}

; Ask Windows to look for new hardware (Device Manager's "Scan for hardware changes"). Nothing is
; disconnected and sound carries on; usually enough for a device that was just switched on.
; A device it finds shows up by itself (Windows tells the script). Needs admin.
ScanAudioDevices() {
    if !RunAsAdminWait("pnputil.exe /scan-devices")
        return
    Sleep(1500)                                   ; give Windows a moment to set up what it found
    ShowFoundDevices()
}

; Run a command as administrator (asking, if the script isn't) and wait for it. False if you said No.
RunAsAdminWait(cmd) {
    TrayTip("Looking for audio devices...", "AHK-Trumpet")
    try RunWait((A_IsAdmin ? "" : "*RunAs ") cmd, , "Hide")
    catch {
        TrayTip("Cancelled.", "AHK-Trumpet")
        return false
    }
    return true
}

ShowFoundDevices() {
    names := ""
    try {
        for d in GetRenderDevices()
            names .= "`n" d.name
    }
    TrayTip(names != "" ? "Devices found:" names : "No output devices found.", "AHK-Trumpet")
}

; When scanning isn't enough: make Windows notice audio devices it missed (e.g. a TV that was off).
; Needs admin. Sound cuts out for a few seconds, and programs reconnect when they next play.
;  1. Scan for hardware changes (same as Device Manager's button)
;  2. Turn the graphics card's HDMI/DisplayPort audio off and on again
;  3. Restart the Windows audio services
ResetAudioDevices() {
    global flyout
    ; The PowerShell script is handed over on its command line (encoded), never written to a file:
    ; a file in Temp could be swapped by another program before it runs as administrator.
    ps := "
    (
$ErrorActionPreference = 'SilentlyContinue'
pnputil.exe /scan-devices | Out-Null
Start-Sleep -Seconds 1
$hdmi = Get-PnpDevice -Class MEDIA -PresentOnly | Where-Object {
    $_.InstanceId -match '^HDAUDIO\\FUNC_01&VEN_(1002|10DE)' -or $_.FriendlyName -match 'HDMI|Display Audio|DisplayPort'
}
foreach ($d in $hdmi) {
    Disable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false
    Start-Sleep -Milliseconds 500
    Enable-PnpDevice -InstanceId $d.InstanceId -Confirm:$false
}
Restart-Service -Name AudioEndpointBuilder -Force
Start-Service -Name Audiosrv
Start-Sleep -Seconds 2
    )"

    if flyout {
        old := flyout, flyout := 0
        old.Destroy()
    }
    if !RunAsAdminWait("powershell.exe -NoProfile -WindowStyle Hidden -EncodedCommand " Base64Utf16(ps))
        return
    DeviceEnumerator(true), PolicyConfig(true)    ; reconnect to the restarted audio service
    if audioNotify {
        audioNotify.watched := 0                  ; the old connection died with the service
        try RegisterAudioNotifications()
    }
    ShowFoundDevices()
}

; Text as UTF-16 bytes in Base64: the form PowerShell's -EncodedCommand takes.
Base64Utf16(s) {
    n := StrLen(s) * 2
    buf := Buffer(n + 2)
    StrPut(s, buf, "UTF-16")
    flags := 0x40000001                            ; CRYPT_STRING_BASE64, no line breaks
    DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf, "UInt", n, "UInt", flags, "Ptr", 0, "UInt*", &len := 0)
    out := Buffer(len * 2)
    DllCall("crypt32\CryptBinaryToStringW", "Ptr", buf, "UInt", n, "UInt", flags, "Ptr", out, "UInt*", &len)
    return StrGet(out, len, "UTF-16")
}

DeviceMenu(row, *) {
    m := Menu()
    seen := Map(), seen.CaseSense := false   ; a menu item with a name already used would replace that one,
    for i, name in row.names {               ; so devices with the same name get "(2)", "(3)"...
        label := base := Lbl(name), n := 1
        while seen.Has(label)
            label := base " (" (++n) ")"
        seen[label] := true
        m.Add(label, PickDevice.Bind(row, i))
        if (i = row.sel)
            m.Check(label)
        if (i = 1)
            m.Add()
    }
    ShowMenu(m)
}

PickDevice(row, i, *) {
    if !SetAppDevice(row.app.pids, row.ids[i])   ; failed (and said so): leave the label as it was
        return
    row.sel := i
    row.label.Text := DevLabel(row.labels[i])
}

; Open / close the device list in place of the main volume (click on the header): swap which
; controls are showing, then grow or shrink the panel smoothly, keeping its bottom edge in place.
ToggleDeviceList(*) {
    global devListOpen
    static busy := false
    if (busy || !(flyout && devView))    ; a second click while it's still moving is ignored
        return
    busy := true
    try {
        devListOpen := !devListOpen
        IconTip("")
        for c in (devListOpen ? devView.normal : devView.list)
            c.Visible := false
        for c in (devListOpen ? devView.list : devView.normal)
            c.Visible := true
        AnimateFlyoutHeight(devListOpen ? devView.outerOpen : devView.outerClosed)
    }
    busy := false
}

; Resize the panel to height h (screen pixels) over about 120 ms, easing out, bottom edge fixed.
AnimateFlyoutHeight(target) {
    hwnd := flyout.Hwnd
    WinGetPos(&x, &y, &w, &h, hwnd)
    bottom := y + h
    steps := 8
    Loop steps {
        t := A_Index / steps
        nh := Round(h + (target - h) * (1 - (1 - t) ** 3))
        DllCall("SetWindowPos", "Ptr", hwnd, "Ptr", 0, "Int", x, "Int", bottom - nh, "Int", w, "Int", nh, "UInt", 0x14)   ; no z-order, no activate
        DllCall("UpdateWindow", "Ptr", hwnd)
        if (A_Index < steps)
            Sleep(10)
    }
}

; A device picked from the list: make it the default, and go back to the volume view.
PickListDevice(id, *) {
    global devListOpen := false
    try SetDefaultDevice(id)
    catch as e
        MsgBox("Couldn't change the default device:`n" e.Message, "AHK-Trumpet", "Icon!")
    SetTimer(OpenFlyout, -100)           ; rebuild so the slider shows the new device
}

ShowMenu(m) {
    global menuOpen, menuClosed
    menuOpen := true
    m.Show()
    menuOpen := false, menuClosed := A_TickCount
    if FlyoutVisible()
        WinActivate(flyout.Hwnd)
}

; ---------- Speaker icons in the flyout (white waves over grey "unused" waves) ----------

; A clickable speaker picture, 40x36, drawn from the Windows icon font so it can have grey waves.
AddSpeaker(g, x, y, onClick) {
    scale := A_ScreenDPI / 96
    sp := {w: Round(40 * scale), h: Round(36 * scale), ch: "", back: "", hot: false}
    sp.pic := g.Add("Picture", "x" x " y" y " w40 h36", "HBITMAP:*" GlyphBitmap(" ", "", BG_CLR, sp.w, sp.h))
    ClickOnRelease(sp.pic, onClick)
    AddHover([{c: sp.pic, render: (on) => (sp.hot := on, DrawSpeaker(sp), IconTip(on ? "Toggle mute" : ""))}])
    return sp
}

SetSpeaker(sp, v, muted) {
    ch := VolGlyph(v, muted)
    if (ch == sp.ch)
        return
    sp.ch := ch, sp.back := VolBack(ch)
    DrawSpeaker(sp)
}

DrawSpeaker(sp) {
    sp.pic.Value := "HBITMAP:*" GlyphBitmap(sp.ch, sp.back, sp.hot ? HOVER_CLR : BG_CLR, sp.w, sp.h)
}

; Draw an icon-font character (with optional dimmed character behind it) onto a solid background.
GlyphBitmap(ch, back, bgHex, w, h) {
    key := "glyph " ch " " back " " bgHex " " w "x" h   ; drawn once, then reused (see RetireBitmaps)
    if bmpCache.Has(key)
        return bmpCache[key]
    if USE_ACRYLIC                                            ; 40% of the way from the background (as seen) to white
        dimHex := LessBlur(MixColor(AddBlur(bgHex), TEXT_CLR, 0.4))
    else
        dimHex := MixColor(bgHex, TEXT_CLR, 0.4)
    hdc := DllCall("CreateCompatibleDC", "Ptr", 0, "Ptr")
    bi := Buffer(40, 0)
    NumPut("UInt", 40, "Int", w, "Int", -h, "UShort", 1, "UShort", 24, bi)   ; 24-bit: no alpha, so it shows as-is
    hbm := DllCall("CreateDIBSection", "Ptr", hdc, "Ptr", bi, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    oldBm := DllCall("SelectObject", "Ptr", hdc, "Ptr", hbm, "Ptr")
    rc := Buffer(16, 0)
    NumPut("Int", w, rc, 8), NumPut("Int", h, rc, 12)
    brush := DllCall("CreateSolidBrush", "UInt", ToRef(bgHex), "Ptr")
    DllCall("FillRect", "Ptr", hdc, "Ptr", rc, "Ptr", brush), DllCall("DeleteObject", "Ptr", brush)
    font := DllCall("CreateFont", "Int", -Round(15 * A_ScreenDPI / 72), "Int", 0, "Int", 0, "Int", 0, "Int", 400
        , "UInt", 0, "UInt", 0, "UInt", 0, "UInt", 1, "UInt", 0, "UInt", 0, "UInt", 5, "UInt", 0, "Str", ICON_FONT, "Ptr")   ; 5 = ClearType
    oldFont := DllCall("SelectObject", "Ptr", hdc, "Ptr", font, "Ptr")
    DllCall("SetBkMode", "Ptr", hdc, "Int", 1)
    if (back != "") {
        DllCall("SetTextColor", "Ptr", hdc, "UInt", ToRef(dimHex))
        DllCall("DrawText", "Ptr", hdc, "Str", back, "Int", -1, "Ptr", rc, "UInt", 0x25)
    }
    DllCall("SetTextColor", "Ptr", hdc, "UInt", ToRef(TEXT_CLR))
    DllCall("DrawText", "Ptr", hdc, "Str", ch, "Int", -1, "Ptr", rc, "UInt", 0x25)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldFont), DllCall("DeleteObject", "Ptr", font)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", oldBm), DllCall("DeleteDC", "Ptr", hdc)
    return bmpCache[key] := hbm
}

; A pill-shaped slider thumb with smooth (anti-aliased) edges, as a w x h bitmap in real pixels.
; Each pixel's edge coverage is worked out exactly, then blended from the background to the colour.
; Drawn once per size and colour, then reused.
PillBitmap(w, h, fgHex, bgHex) {
    key := "pill " w "x" h " " fgHex " " bgHex
    if bmpCache.Has(key)
        return bmpCache[key]
    fg := Integer("0x" fgHex), bg := Integer("0x" bgHex)
    bi := Buffer(40, 0)
    NumPut("UInt", 40, "Int", w, "Int", -h, "UShort", 1, "UShort", 24, bi)   ; 24-bit, top-down
    hbm := DllCall("CreateDIBSection", "Ptr", 0, "Ptr", bi, "UInt", 0, "Ptr*", &bits := 0, "Ptr", 0, "UInt", 0, "Ptr")
    stride := (w * 3 + 3) & ~3
    r := Min(w, h) / 2                                        ; fully rounded ends
    ax := r, ay := r, bx := w - r, by := h - r                ; the pill's centre line
    Loop h {
        py := A_Index - 0.5, row := bits + (A_Index - 1) * stride
        Loop w {
            px := A_Index - 0.5
            qx := Max(ax, Min(px, bx)), qy := Max(ay, Min(py, by))   ; nearest point on the centre line
            cover := Max(0, Min(1, r + 0.5 - Sqrt((px - qx) ** 2 + (py - qy) ** 2)))
            p := row + (A_Index - 1) * 3
            Loop 3 {                                          ; blue, green, red
                sh := (A_Index - 1) * 8
                cb := (bg >> sh) & 0xFF, cf := (fg >> sh) & 0xFF
                NumPut("UChar", Round(cb + (cf - cb) * cover), p, A_Index - 1)
            }
        }
    }
    return bmpCache[key] := hbm
}

; Bitmaps drawn once and reused: the controls get them with "HBITMAP:*", so they never free them.
; When the colours change, the windows are rebuilt with new ones. The old set is kept until the
; next change (a window may still be showing it), then freed.
RetireBitmaps() {
    global bmpCache, bmpRetired
    for , h in bmpRetired
        DllCall("DeleteObject", "Ptr", h)
    bmpRetired := bmpCache, bmpCache := Map()
}

; On exit: stop Windows' audio notifications, then make every window of ours fully transparent and
; without blur before it's destroyed, so nothing can flash on screen while the script closes.
CleanUpOnExit(*) {
    global exiting := true
    ; Stop handling window messages first: Windows sends a few (repaint, deactivate...) while the
    ; windows are being torn down, and handling them then would touch windows that are already gone.
    for msg, fn in Map(0x404, OnTrayIcon, 0x6, OnActivate, 0x320, OnAccentChange, 0x1A, OnAccentChange
            , 0x85, PaintBorder, 0x86, PaintBorder, 0x201, OnLButtonDown, 0x203, OnLButtonDown
            , 0x202, OnLButtonUp, 0x20A, OnMouseWheel, 0x215, OnCaptureChanged)
        OnMessage(msg, fn, 0)
    if audioNotify {
        OnMessage(AudioEventMsg(), OnAudioEvent, 0)
        OnMessage(DeviceEventMsg(), OnDeviceEvent, 0)
        if audioNotify.watched
            try ComCall(4, audioNotify.watched, "Ptr", audioNotify.volObj.Ptr)        ; UnregisterControlChangeNotify
        try ComCall(7, DeviceEnumerator(), "Ptr", audioNotify.devObj.Ptr)            ; UnregisterEndpointNotificationCallback
    }
    try FastShellTips(false)             ; leave the tray's tooltip delay as Windows had it
    for w in [flyout, volPop ? volPop.gui : 0, volPop ? volPop.fade.gui : 0, iconTipGui, liveTipGui]
        if w {
            try WinSetTransparent(0, w.Hwnd)
            try SetAccent(w.Hwnd, 0, 0)
            try w.Destroy()
        }
    return 0                             ; carry on exiting
}

; While exiting, any error is just noted in the log (if on), not shown: the box would only flash up.
QuietWhileExiting(e, mode) {
    if !exiting
        return                           ; normal error dialog
    Log("error while exiting: " e.Message " (line " e.Line ")")
    return 1                             ; handled, no dialog
}

; ---------- Clicks that act on release, like Windows buttons ----------
; (A plain static control's Click event fires as soon as the button goes down.)
ClickOnRelease(ctrl, fn) {
    ctrl.Opt("+0x100")                   ; SS_NOTIFY: the control gets the mouse itself
    clickables[ctrl.Hwnd] := {ctrl: ctrl, fn: fn}
}

OnLButtonUp(wParam, lParam, msg, hwnd) {
    global pressedCtl
    if !pressedCtl
        return
    pressed := pressedCtl, pressedCtl := 0
    DllCall("ReleaseCapture")
    CoordMode("Mouse", "Screen")
    MouseGetPos(, , , &under, 2)
    if (under = pressed && clickables.Has(pressed)) {    ; released over the same control: that's a click
        c := clickables[pressed]
        SetTimer(() => c.fn.Call(c.ctrl, ""), -1)
    }
    return 0
}

; The mouse was taken away mid-press (Alt+Tab, Start menu...): no button-up will come, so forget the press.
OnCaptureChanged(wParam, lParam, msg, hwnd) {
    global pressedCtl
    if (pressedCtl && hwnd = pressedCtl && lParam != pressedCtl)
        pressedCtl := 0
}

; Small dark tooltip for the panel's icons ("Toggle mute"), shown after a short hover like Windows.
IconTip(text) {
    global iconTipText := text
    SetTimer(ShowIconTip, text = "" ? 0 : -600)
    if (text = "" && iconTipGui)
        iconTipGui.Hide()
}

ShowIconTip() {
    global iconTipGui
    if (iconTipText = "" || pressedCtl || !FlyoutVisible())
        return
    if iconTipGui
        iconTipGui.Destroy()
    iconTipGui := Gui("-Caption +ToolWindow +AlwaysOnTop +Border +E0x08000020")   ; no focus, clicks pass through
    iconTipGui.BackColor := "2B2B2B"
    iconTipGui.MarginX := 8, iconTipGui.MarginY := 5
    iconTipGui.SetFont("s9 cFFFFFF", "Segoe UI")
    iconTipGui.Add("Text", "", iconTipText)
    iconTipGui.Show("Hide AutoSize")
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my)
    WinGetPos(, , &w, &h, iconTipGui.Hwnd)
    y := my + Round(22 * A_ScreenDPI / 96)                  ; below the pointer, like Windows
    if (y + h > A_ScreenHeight)
        y := my - h - 8
    iconTipGui.Show("NA x" (mx - w // 2) " y" y)
}

; ---------- Hover highlight ----------

HoverItem(ctrl, size, face, fg) => {c: ctrl, size: size, face: face, fg: fg}

AddHover(items) {
    static nextId := 0
    grp := {id: ++nextId, items: items}
    for it in items
        hovers[it.c.Hwnd] := grp
}

SetHover(grp, on) {
    for it in grp.items {
        if it.HasOwnProp("render") {     ; speaker icons redraw their picture
            it.render.Call(on)
            continue
        }
        it.c.Opt("Background" (on ? HOVER_CLR : BG_CLR))
        if (it.fg != TEXT_CLR)           ; grey text turns white (the app's device label); the rest stay white
            it.c.SetFont(FONT_Q it.size " c" (on ? TEXT_CLR : it.fg), it.face)
        it.c.Redraw()
    }
}

CheckHover() {
    global hoveredId, hoveredGrp, hoverSliderIdx
    if !FlyoutVisible() {
        SetTimer(CheckHover, 0)
        return
    }
    if menuOpen
        return
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my, &win, &ctl, 2)
    onFlyout := (win = flyout.Hwnd)

    ; Highlighted rows / links
    grp := (onFlyout && hovers.Has(ctl)) ? hovers[ctl] : 0
    newId := grp ? grp.id : 0
    if (newId != hoveredId) {
        if hoveredGrp                     ; un-highlight the old one
            SetHover(hoveredGrp, false)
        if grp
            SetHover(grp, true)
        hoveredId := newId, hoveredGrp := grp
    }

    ; Slider under the mouse
    idx := 0
    if onFlyout {
        pt := Buffer(8)
        NumPut("Int", mx, "Int", my, pt)
        DllCall("ScreenToClient", "Ptr", flyout.Hwnd, "Ptr", pt)
        scale := A_ScreenDPI / 96
        idx := SliderAt(NumGet(pt, 0, "Int") / scale, NumGet(pt, 4, "Int") / scale)
    }
    if (idx != hoverSliderIdx) {
        if (hoverSliderIdx && hoverSliderIdx <= sliders.Length)
            PaintSlider(sliders[hoverSliderIdx], false)
        if idx
            PaintSlider(sliders[idx], true)
        hoverSliderIdx := idx
    }
}

; ---------- Slider (Windows 10 style: thin rail, accent fill, rounded thumb) ----------

AddSlider(g, x, cy, w, value, onChange, big := false) {   ; big: the main volume's larger number
    track := g.Add("Text", "x" x " y" (cy - 1) " w" w " h2 +0x4000000 Background" TRACK_CLR)
    fill  := g.Add("Text", "x" x " y" (cy - 1) " w1 h2 +0x4000000 Background" ACCENT_CLR)
    scale := A_ScreenDPI / 96
    tw := Round(8 * scale), th := Round(24 * scale)       ; thumb size in real pixels
    thumb := g.Add("Picture", "x" x " y" (cy - 12) " w8 h24 +0x4000000", "HBITMAP:*" PillBitmap(tw, th, THUMB_CLR, BG_CLR))
    if big {                             ; larger and semibold, like Windows' volume number
        g.SetFont(FONT_Q "s17 w400 c" TEXT_CLR, "Segoe UI Semibold")
        pct := g.Add("Text", "x" (x + w + 2) " y" (cy - 17) " w48 h34 +0x200 Right", "")
    } else {
        g.SetFont(FONT_Q "s13 w400 c" TEXT_CLR, "Segoe UI")
        pct := g.Add("Text", "x" (x + w + 6) " y" (cy - 14) " w44 h28 +0x200 Right", "")
    }
    for c in [fill, thumb]               ; keep fill and thumb drawn above the rail
        DllCall("SetWindowPos", "Ptr", c.Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    s := {x: x, w: w, y: cy, track: track, fill: fill, thumb: thumb, tw: tw, th: th, pct: pct, value: -1, onChange: onChange
        , top: cy - 14, bottom: cy + 14, adjust: 0, ding: false}
    ; Where it really is, in screen pixels: it's moved in these units (see PlaceSlider).
    tr := CtrlRect(track), hr := CtrlRect(thumb)
    s.parent := DllCall("GetParent", "Ptr", track.Hwnd, "Ptr")
    s.px := tr.x, s.py := tr.y, s.pw := tr.w, s.ph := tr.h, s.thumbY := hr.y, s.frac := 0
    s.rc := Buffer(16)                   ; the area that changes when it moves: rail plus thumb overhang
    NumPut("Int", tr.x - tw, "Int", hr.y, "Int", tr.x + tr.w + tw, "Int", hr.y + th, s.rc)
    SetSlider(s, value)
    sliders.Push(s)
    return s
}

SetSlider(s, v) {
    s.value := v
    PlaceSlider(s, v / 100)
    s.pct.Text := v
}

; Put the fill and thumb at frac (0-1) of the rail: both moved at once without drawing, then just
; the slider's own strip repainted once (moved one at a time, each move repainted the panel).
PlaceSlider(s, frac) {
    s.frac := frac
    MoveFillThumb(s.fill, s.px, s.py, Max(Round(s.pw * frac), 1), s.ph, s.thumb, s.px + Round((s.pw - s.tw) * frac), s.thumbY)
    DllCall("RedrawWindow", "Ptr", s.parent, "Ptr", s.rc, "Ptr", 0, "UInt", 0x185)    ; invalidate, erase, children, now
}

PaintSlider(s, hot) {
    s.thumb.Value := "HBITMAP:*" PillBitmap(s.tw, s.th, hot ? THUMB_HOVER_CLR : THUMB_CLR, BG_CLR)
    s.track.Opt("Background" (hot ? TRACK_HOVER_CLR : TRACK_CLR))
    s.thumb.Redraw(), s.track.Redraw(), s.fill.Redraw()
}

SliderAt(x, y) {
    for i, s in sliders
        if DllCall("IsWindowVisible", "Ptr", s.track.Hwnd) && (x >= s.x - 8 && x <= s.x + s.w + 8 && y >= s.y - 14 && y <= s.y + 14)
            return i
    return 0
}

OnLButtonDown(wParam, lParam, msg, hwnd) {
    global pressedCtl
    if clickables.Has(hwnd) {            ; an icon / label: remember it, act on release (OnLButtonUp)
        pressedCtl := hwnd
        DllCall("SetCapture", "Ptr", hwnd)
        IconTip("")
        return 0
    }
    if OnPopup(hwnd) {                   ; the scroll pop-up: drag its bar
        DragPopBar(volPop)
        return 0
    }
    if !(flyout && hwnd = flyout.Hwnd)
        return
    scale := A_ScreenDPI / 96
    idx := SliderAt((lParam & 0xFFFF) / scale, ((lParam >> 16) & 0xFFFF) / scale)
    if idx {
        DragSlider(sliders[idx])
        return 0
    }
}

OnMouseWheel(wParam, lParam, msg, hwnd) {
    step := ((wParam >> 16) & 0xFFFF) > 0x7FFF ? -2 : 2     ; wheel down / up
    if OnPopup(hwnd) {                   ; over the scroll pop-up: same as over the tray icon
        try ShowVolumePopup(AdjustMaster(step))
        return 0
    }
    if !(FlyoutVisible() && OnGui(flyout, hwnd))
        return
    x := lParam & 0xFFFF, y := (lParam >> 16) & 0xFFFF       ; screen position
    x := x > 0x7FFF ? x - 0x10000 : x, y := y > 0x7FFF ? y - 0x10000 : y
    pt := Buffer(8)
    NumPut("Int", x, "Int", y, pt)
    DllCall("ScreenToClient", "Ptr", flyout.Hwnd, "Ptr", pt)
    cy := NumGet(pt, 4, "Int") / (A_ScreenDPI / 96)
    for s in sliders {
        if (cy >= s.top && cy < s.bottom && DllCall("IsWindowVisible", "Ptr", s.track.Hwnd)) {   ; not while the device list hides it
            try s.adjust.Call(step)              ; no ding for the wheel, only for click / drag
            return 0
        }
    }
}

TrayScroll(step) {
    static reported := false
    if DEBUG_LOG
        Log("wheel " step "  icon " RectText(trayRect) "  mouse " MouseText() (MouseInRect(trayRect) ? "" : "  -> ignored, not over icon"))
    if !MouseInRect(trayRect)            ; the mouse just left the icon: leave the scroll to whatever is there
        return
    try {
        v := AdjustMaster(step)
        HideLiveTip()                    ; the pop-up replaces the tooltip while scrolling
        if !FlyoutVisible()   ; the open panel shows it already
            ShowVolumePopup(v)
    } catch as e {
        if !reported {                   ; say what went wrong once, instead of failing silently
            reported := true
            MsgBox("Volume pop-up error:`n" e.Message "`n" e.Extra "`nLine " e.Line ": " e.What, "AHK-Trumpet", "Icon!")
        }
    }
}

; ---------- Scroll pop-up: slim vertical volume bar above the tray icon ----------

ShowVolumePopup(v) {
    global volPop
    if !volPop {                         ; build once
        ; The pop-up itself is never "layered" (Windows won't blur those): it shows through by drawing
        ; on black, over the blur. A second window waits hidden; that's the one that fades (FadeOut).
        volPop := MakePopWindow()
        volPop.fade := MakeFadeWindow(volPop)
        volPop.last := 0, volPop.leftAt := 0, volPop.fadeAt := 0
    }
    p := volPop
    p.num.Text := v
    PlacePopBar(p, v / 100)
    p.last := A_TickCount, p.leftAt := 0

    if !DllCall("IsWindowVisible", "Ptr", p.gui.Hwnd) {    ; appearing (or coming back mid-fade)
        if p.fadeAt {                                      ; same place as the fading copy
            WinGetPos(&x, &y, , , p.fade.gui.Hwnd)
        } else {                                           ; centre it above the icon
            if !(r := TrayIconRect() || trayRect)          ; Explorer busy: use the last known position
                return
            WinGetPos(, , &w, &h, p.gui.Hwnd)
            MonitorGetWorkArea(MonitorGetPrimary(), &wl, &wt, &wr, &wb)
            x := Max(wl, Min((r.left + r.right) // 2 - w // 2, wr - w))
            y := Min(r.top, wb) - h - 8                    ; just above the taskbar
        }
        ; top of the always-on-top windows, shown without taking focus
        DllCall("SetWindowPos", "Ptr", p.gui.Hwnd, "Ptr", -1, "Int", x, "Int", y, "Int", 0, "Int", 0, "UInt", 0x51)
        DllCall("UpdateWindow", "Ptr", p.gui.Hwnd)
        if p.fadeAt {
            p.fade.gui.Hide()
            p.fadeAt := 0
        }
    }
    SetTimer(VolPopupTick, 30)
    if DEBUG_LOG
        Log("pop-up shown " v "  mouse " MouseText())
}

; The pop-up window (44 x 178): number on top, slider below.
MakePopWindow() {
    g := Gui("-Caption +ToolWindow +AlwaysOnTop +Border +E0x08000000")   ; E0x08000000: never takes focus
    g.BackColor := POP_BG
    g.MarginX := 0, g.MarginY := 0
    g.SetFont(FONT_Q "s11 c" TEXT_CLR, "Segoe UI")
    num := g.Add("Text", "x0 y8 w44 h22 +0x200 Center", "")
    track := g.Add("Text", "x21 y38 w2 h122 +0x4000000 Background" POP_TRACK_CLR)
    fill  := g.Add("Text", "x21 y159 w2 h1 +0x4000000 Background" POP_FILL_CLR)
    scale := A_ScreenDPI / 96
    tw := Round(22 * scale), th := Round(8 * scale)
    thumb := g.Add("Picture", "x11 y38 w22 h8 +0x4000000", "HBITMAP:*" PillBitmap(tw, th, POP_THUMB_CLR, POP_BG))
    g.Add("Text", "x0 y170 w44 h8")      ; bottom padding
    for c in [fill, thumb]               ; keep fill and thumb drawn above the rail
        DllCall("SetWindowPos", "Ptr", c.Hwnd, "Ptr", 0, "Int", 0, "Int", 0, "Int", 0, "Int", 0, "UInt", 0x13)
    p := {gui: g, num: num, track: track, fill: fill, thumb: thumb, tw: tw, th: th}
    ; Where things really are, in screen pixels: the fill and thumb are moved in these exact units
    ; so nothing drifts by a rounding pixel (the fill's bottom stays put on the rail's bottom).
    tr := CtrlRect(track), fr := CtrlRect(fill), hr := CtrlRect(thumb)
    p.railTop := tr.y, p.railBottom := tr.y + tr.h
    p.fillX := fr.x, p.fillW := fr.w, p.thumbX := hr.x
    if PopBlurred()
        EnableAcrylic(g.Hwnd)
    else
        SetAccent(g.Hwnd, 2, 0xFF1F1F1F)  ; plain dark tint
    g.Show("Hide")
    return p
}

; The window that fades: just a picture, the same size as the pop-up. When the fade starts it gets
; a snapshot of the pop-up exactly as it is on screen (blur, border and all), so swapping one for
; the other changes nothing you can see. Being "layered", Windows fades it smoothly by itself.
MakeFadeWindow(p) {
    WinGetPos(, , &w, &h, p.gui.Hwnd)
    g := Gui("-Caption +ToolWindow +AlwaysOnTop -DPIScale +E0x08000020")   ; no focus, clicks pass through
    g.MarginX := 0, g.MarginY := 0
    pic := g.Add("Picture", "x0 y0 w" w " h" h)
    WinSetTransparent(0, g.Hwnd)
    g.Show("Hide w" w " h" h)
    return {gui: g, pic: pic, w: w, h: h}
}

; What's on screen in a rectangle, as a bitmap.
ScreenShot(x, y, w, h) {
    sdc := DllCall("GetDC", "Ptr", 0, "Ptr")
    mdc := DllCall("CreateCompatibleDC", "Ptr", sdc, "Ptr")
    hbm := DllCall("CreateCompatibleBitmap", "Ptr", sdc, "Int", w, "Int", h, "Ptr")
    old := DllCall("SelectObject", "Ptr", mdc, "Ptr", hbm, "Ptr")
    DllCall("BitBlt", "Ptr", mdc, "Int", 0, "Int", 0, "Int", w, "Int", h, "Ptr", sdc, "Int", x, "Int", y, "UInt", 0x00CC0020)   ; SRCCOPY
    DllCall("SelectObject", "Ptr", mdc, "Ptr", old)
    DllCall("DeleteDC", "Ptr", mdc)
    DllCall("ReleaseDC", "Ptr", 0, "Ptr", sdc)
    return hbm
}

; Move the fill and the thumb together without drawing, then repaint once: drawn one at a
; time, fast scrolling could show a frame with the rail through the thumb. frac: 0-1 of the way up.
PlacePopBar(p, frac) {
    p.frac := frac
    railH := p.railBottom - p.railTop
    fillH := Max(Round(railH * frac), 1)
    p.thumbY := p.railTop + Round((railH - p.th) * (1 - frac))
    MoveFillThumb(p.fill, p.fillX, p.railBottom - fillH, p.fillW, fillH, p.thumb, p.thumbX, p.thumbY)
    DllCall("RedrawWindow", "Ptr", p.gui.Hwnd, "Ptr", 0, "Ptr", 0, "UInt", 0x185)   ; invalidate, erase, children, now
}

FlyoutVisible() => flyout && DllCall("IsWindowVisible", "Ptr", flyout.Hwnd)

; Show a volume change: on the panel if it's open (which also updates the tray), else on the tray.
RefreshVolume() => (master && FlyoutVisible()) ? UpdateMaster() : UpdateTray()

; Move a slider's fill (to x, y, size w x h) and its thumb (to tx, ty) together, without drawing:
; the caller repaints once, so no frame ever shows one moved and not the other. Real pixels.
MoveFillThumb(fillCtl, x, y, w, h, thumbCtl, tx, ty) {
    hdwp := DllCall("BeginDeferWindowPos", "Int", 2, "Ptr")
    hdwp := DllCall("DeferWindowPos", "Ptr", hdwp, "Ptr", fillCtl.Hwnd, "Ptr", 0, "Int", x, "Int", y
        , "Int", w, "Int", h, "UInt", 0x1C, "Ptr")                ; no z-order change, no activate, no redraw
    hdwp := DllCall("DeferWindowPos", "Ptr", hdwp, "Ptr", thumbCtl.Hwnd, "Ptr", 0, "Int", tx, "Int", ty
        , "Int", 0, "Int", 0, "UInt", 0x1D, "Ptr")                ; same, and keep its size
    DllCall("EndDeferWindowPos", "Ptr", hdwp)
}

OnGui(g, hwnd) => g && (hwnd = g.Hwnd || DllCall("GetParent", "Ptr", hwnd, "Ptr") = g.Hwnd)   ; the window or one of its controls
OnPopup(hwnd) => volPop && OnGui(volPop.gui, hwnd)

PopupVisible() => volPop && (DllCall("IsWindowVisible", "Ptr", volPop.gui.Hwnd) || volPop.fadeAt)

VolPopupTick() {
    try FadeStep()
    catch as e {                         ; never leave the pop-up stuck on screen
        Log("pop-up fade error: " e.Message " (line " e.Line ")")
        HideVolumePopup()
    }
}

FadeStep() {
    p := volPop
    if !p {
        SetTimer(VolPopupTick, 0)
        return
    }
    if !p.fadeAt {                       ; not fading yet. Stay while...
        if (dragging || MouseOverWindow(p.gui.Hwnd)) {   ; ...you're on the pop-up itself
            p.leftAt := 0
            return
        }
        if MouseInRect(trayRect) {
            p.leftAt := 0
            if (A_TickCount - p.last < 1500)        ; ...you're scrolling on the icon
                return
        } else {
            if !p.leftAt
                p.leftAt := A_TickCount
            if (A_TickCount - p.leftAt < POP_LEAVE_DELAY)   ; ...and a moment after the mouse leaves
                return
        }
        StartPopFade(p)
        return
    }
    ; (fading: FadeOut is running the window itself)
}

; Swap the blurred pop-up for the fading window with no frame in between: it gets a snapshot of
; the pop-up, is put exactly on top, and only once Windows has shown it is the pop-up hidden.
StartPopFade(p) {
    SetTimer(VolPopupTick, 0)
    f := p.fade, fh := f.gui.Hwnd
    WinGetPos(&x, &y, , , p.gui.Hwnd)
    f.pic.Value := "HBITMAP:" ScreenShot(x, y, f.w, f.h)  ; (the picture owns and frees the bitmap)
    DllCall("SetLayeredWindowAttributes", "Ptr", fh, "UInt", 0, "UChar", 0, "UInt", 2)     ; invisible until painted
    DllCall("SetWindowPos", "Ptr", fh, "Ptr", -1, "Int", x, "Int", y, "Int", 0, "Int", 0, "UInt", 0x51)   ; on top, no focus, show
    DllCall("UpdateWindow", "Ptr", fh)
    DllCall("SetLayeredWindowAttributes", "Ptr", fh, "UInt", 0, "UChar", 255, "UInt", 2)
    DllCall("dwmapi\DwmFlush")          ; wait for that to reach the screen
    p.gui.Hide()
    Log("pop-up fade starts")
    FadeOut(p)
}

; Fade out over POP_FADE_MS, one step per screen refresh (DwmFlush waits for the next one), with
; the fade worked out from a precise clock each time: every frame lands exactly where it should,
; so it stays smooth at any refresh rate. Stops at once if you scroll again or the panel opens.
FadeOut(p) {
    freq := QpcFreq()
    DllCall("QueryPerformanceCounter", "Int64*", &t0 := 0)
    p.fadeAt := t0
    fh := p.fade.gui.Hwnd
    Loop {
        DllCall("QueryPerformanceCounter", "Int64*", &now := 0)
        t := (now - t0) * 1000 / freq / POP_FADE_MS
        if (t >= 1) {
            if (IsObject(volPop) && ObjPtr(volPop) = ObjPtr(p))   ; (not if the pop-up was rebuilt meanwhile)
                HideVolumePopup()
            return
        }
        DllCall("SetLayeredWindowAttributes", "Ptr", fh, "UInt", 0, "UChar", Round(255 * (1 - t)), "UInt", 2)
        WaitForFrame()
        Sleep(-1)                        ; let a scroll or click get in
        if (p.fadeAt != t0)              ; ...and if one did, it has taken over
            return
        if MouseOverWindow(fh) {         ; the mouse came onto it: bring it back
            try ShowVolumePopup(CurrentVolume())
            catch
                continue
            return
        }
    }
}

; Is the mouse over this window? (Real pixels, like the window's own position.)
MouseOverWindow(hwnd) {
    rc := Buffer(16), pt := Buffer(8)
    DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc)
    DllCall("GetCursorPos", "Ptr", pt)
    x := NumGet(pt, 0, "Int"), y := NumGet(pt, 4, "Int")
    return x >= NumGet(rc, 0, "Int") && x < NumGet(rc, 8, "Int") && y >= NumGet(rc, 4, "Int") && y < NumGet(rc, 12, "Int")
}

; The default device's volume as the pop-up shows it (0 while muted).
CurrentVolume() => ShownVolume(EndpointVolume(GetDefaultDevice()))

; Drag the scroll pop-up's bar: like the panel's sliders (DragSlider), but up and down. The
; thumb follows the mouse pixel for pixel, once per screen refresh; ding when you let go.
DragPopBar(p) {
    global dragging
    pt := Buffer(8)
    MouseY() {                           ; the mouse's y in the pop-up, in real pixels
        DllCall("GetCursorPos", "Ptr", pt)
        DllCall("ScreenToClient", "Ptr", p.gui.Hwnd, "Ptr", pt)
        return NumGet(pt, 4, "Int")
    }
    my := MouseY()
    if (my < p.railTop - p.th)           ; the number: not part of the bar
        return
    ev := EndpointVolume(GetDefaultDevice())
    railH := p.railBottom - p.railTop
    ; Grabbed by the thumb: keep hold of it where it was grabbed. Clicked on the rail: centre it there.
    grab := (my >= p.thumbY && my < p.thumbY + p.th) ? my - (p.thumbY + p.th / 2) : 0
    dragging := true
    DllCall("SetCapture", "Ptr", p.gui.Hwnd)
    v := -1, lastY := ""
    try {
        Loop {
            if (my != lastY) {
                lastY := my
                frac := Min(Max(1 - (my - grab - p.railTop - p.th / 2) / (railH - p.th), 0), 1)
                if ((nv := Round(frac * 100)) != v) {
                    v := nv, p.num.Text := v
                    SetVolumeUnmuted(ev, v)
                }
                PlacePopBar(p, frac)             ; (after the number, so one repaint shows both)
            }
            if !GetKeyState("LButton", "P")
                break
            WaitForFrame()
            Sleep(-1)                    ; let other messages through
            my := MouseY()
        }
        PlacePopBar(p, v / 100)          ; settle the thumb on the value's own spot
        p.last := A_TickCount, p.leftAt := 0
    }
    DllCall("ReleaseCapture")
    EndDrag(true)
}

; Wait until the screen shows its next frame (whatever its refresh rate). If Windows didn't wait
; (an error, or nothing being drawn, e.g. the screen is locked), wait a little instead, so a
; loop calling this never spins flat out.
WaitForFrame() {
    freq := QpcFreq()
    DllCall("QueryPerformanceCounter", "Int64*", &before := 0)
    hr := DllCall("dwmapi\DwmFlush")
    DllCall("QueryPerformanceCounter", "Int64*", &after := 0)
    if (hr || (after - before) * 1000 / freq < 2)
        DllCall("Sleep", "UInt", 8)
}

QpcFreq() {                              ; ticks per second of the precise clock
    static freq := 0
    if !freq
        DllCall("QueryPerformanceFrequency", "Int64*", &freq)
    return freq
}

; A control's position and size in its window, in real screen pixels.
CtrlRect(ctrl) {
    rc := Buffer(16)
    DllCall("GetWindowRect", "Ptr", ctrl.Hwnd, "Ptr", rc)
    DllCall("MapWindowPoints", "Ptr", 0, "Ptr", DllCall("GetParent", "Ptr", ctrl.Hwnd, "Ptr"), "Ptr", rc, "UInt", 2)
    x := NumGet(rc, 0, "Int"), y := NumGet(rc, 4, "Int")
    return {x: x, y: y, w: NumGet(rc, 8, "Int") - x, h: NumGet(rc, 12, "Int") - y}
}

HideVolumePopup() {
    SetTimer(VolPopupTick, 0)
    if !volPop
        return
    try volPop.gui.Hide()
    try volPop.fade.gui.Hide()
    volPop.fadeAt := 0
}

; Windows won't refresh a tray tooltip that's already showing. So while the mouse rests on the
; icon, Windows' tooltip is kept hidden and the script shows its own look-alike in the same place,
; kept up to date, until the mouse leaves the icon (scrolling swaps it for the volume pop-up). It's sized and placed before it appears,
; so it doesn't flicker or jump.
ShowLiveTip() {
    global liveTipText, liveTipGui
    static tip := 0, txt := 0, tipX := 0, tipY := 0
    fresh := (liveTipText = "")          ; appearing now (vs. updating one that's already up)
    PopShellTip()
    if !tip {                            ; build once: white box, grey 1px border, like a Windows 10 tooltip
        ; E0x80020: layered + transparent, so clicks go through to the tray icon underneath, as with
        ; Windows' own tooltip (it covers the top of the icon). Transparent alone doesn't let them through.
        tip := Gui("-Caption +ToolWindow +AlwaysOnTop +E0x80020 -DPIScale")
        DllCall("SetLayeredWindowAttributes", "Ptr", tip.Hwnd, "UInt", 0, "UChar", 255, "UInt", 2)   ; LWA_ALPHA: fully opaque
        tip.BackColor := "767676"
        tip.MarginX := 0, tip.MarginY := 0
        tip.SetFont("s9 c575757", "Segoe UI")
        txt := tip.Add("Text", "x1 y1 w10 h10 +0x200 Center BackgroundFFFFFF", "")
    }
    liveTipText := A_IconTip
    if (liveTipText = "") {
        tip.Hide()
        return
    }
    ; measure the text in the tooltip's font
    hdc := DllCall("GetDC", "Ptr", txt.Hwnd, "Ptr")
    old := DllCall("SelectObject", "Ptr", hdc, "Ptr", SendMessage(0x31, 0, 0, txt), "Ptr")   ; WM_GETFONT
    DllCall("GetTextExtentPoint32", "Ptr", hdc, "Str", liveTipText, "Int", StrLen(liveTipText), "Int64*", &sz := 0)
    DllCall("SelectObject", "Ptr", hdc, "Ptr", old), DllCall("ReleaseDC", "Ptr", txt.Hwnd, "Ptr", hdc)
    scale := A_ScreenDPI / 96
    w := (sz & 0xFFFFFFFF) + Round(10 * scale), h := (sz >> 32) + Round(4 * scale)   ; padding: 5px sides, 2px top/bottom

    txt.Text := liveTipText
    txt.Move(1, 1, w, h)
    if fresh {                           ; like Windows: place it at the mouse, just above the pointer
        CoordMode("Mouse", "Screen")
        MouseGetPos(&mx, &my)
        tipX := mx, tipY := my - (h + 2) - Round(2 * scale)
    }
    ; keep it on the screen the mouse is on
    x := tipX, y := tipY
    Loop MonitorGetCount() {
        MonitorGet(A_Index, &ml, &mt, &mr, &mb)
        if (tipX >= ml && tipX < mr && tipY + h >= mt && tipY < mb) {
            x := Max(ml, Min(x, mr - (w + 2)))
            y := Max(mt, Min(y, mb - (h + 2)))
            break
        }
    }
    tip.Show("NA x" x " y" y " w" (w + 2) " h" (h + 2))
    liveTipGui := tip
    if fresh
        FastShellTips(true)              ; the next icon's tooltip comes at once, as between Windows' own
    SetTimer(WatchLiveTip, 50)
}

HideLiveTip() {
    global liveTipText
    try liveTipGui.Hide()
    if (liveTipText != "")               ; was showing: Windows' normal delay back in a moment
        SetTimer(RestoreShellTips, -1000)
    liveTipText := ""
    SetTimer(WatchLiveTip, 0)
}

WatchLiveTip() {
    if !MouseOverTrayIcon() {
        HideLiveTip()
        return
    }
    PopShellTip()                        ; keep Windows' copy from showing on top
    if (A_IconTip != liveTipText)        ; volume changed some other way: refresh ours
        ShowLiveTip()
}

; The tray's tooltip window in Explorer (it shows every tray icon's tooltip), or 0. Found once,
; again only if Explorer restarted.
TrayTooltip() {
    static tt := 0
    if !(tt && DllCall("IsWindow", "Ptr", tt)) {
        tt := 0
        try {
            if (tb := TrayToolbar())
                tt := SendMessage(0x423, 0, 0, tb, , , , , 300)   ; TB_GETTOOLTIPS
        }
    }
    return tt
}

; Is Windows showing a tray tooltip (another icon's) right now?
ShellTipShowing() => (tt := TrayTooltip()) && DllCall("IsWindowVisible", "Ptr", tt)

; Hide the tooltip Windows is showing for the tray (TTM_POP).
PopShellTip() {
    if ShellTipShowing()
        DllCall("PostMessage", "Ptr", TrayTooltip(), "UInt", 0x41C, "Ptr", 0, "Ptr", 0)
}

; Screen rectangle of this script's tray icon, or 0 if Windows won't say.
TrayIconRect() {
    static nii := 0
    if !nii {
        size := A_PtrSize = 8 ? 40 : 28                      ; NOTIFYICONIDENTIFIER
        nii := Buffer(size, 0)
        NumPut("UInt", size, nii, 0)
        NumPut("Ptr", A_ScriptHwnd, nii, A_PtrSize)
        NumPut("UInt", 1028, nii, A_PtrSize * 2)             ; AutoHotkey's tray icon ID
    }
    rect := Buffer(16, 0)
    if DllCall("shell32\Shell_NotifyIconGetRect", "Ptr", nii, "Ptr", rect, "Int") != 0
        return 0
    return {left: NumGet(rect, 0, "Int"), top: NumGet(rect, 4, "Int"), right: NumGet(rect, 8, "Int"), bottom: NumGet(rect, 12, "Int")}
}

; Debug log (DEBUG_LOG): one line per event, with the time in ms.
; (Callers whose message is costly to build check DEBUG_LOG first, so nothing is built when it's off.)
Log(msg) {
    if DEBUG_LOG
        try FileAppend(FormatTime(, "HH:mm:ss") "." Format("{:03}", Mod(A_TickCount, 1000)) "  " msg "`n", A_ScriptDir "\AHK-Trumpet.log", "UTF-8")
}
RectText(r) => r ? r.left "," r.top "-" r.right "," r.bottom : "none"
ActiveText() {
    name := "?"
    try name := WinGetProcessName("A") " (" WinGetClass("A") ")"
    try return name (IsElevatedWindow(WinGetID("A")) ? " RUNS AS ADMIN" : "") (A_IsAdmin ? "  [script is admin]" : "")
    return name
}
; Does this window's program run as administrator? (If we can't even look, it's elevated.)
IsElevatedWindow(hwnd) {
    pid := WinGetPID(hwnd)
    hProc := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")   ; PROCESS_QUERY_LIMITED_INFORMATION
    if !hProc
        return true
    elevated := 0
    if DllCall("advapi32\OpenProcessToken", "Ptr", hProc, "UInt", 0x8, "Ptr*", &hTok := 0) {   ; TOKEN_QUERY
        DllCall("advapi32\GetTokenInformation", "Ptr", hTok, "Int", 20, "UInt*", &elevated, "UInt", 4, "UInt*", &len := 0)   ; TokenElevation
        DllCall("CloseHandle", "Ptr", hTok)
    } else
        elevated := 1
    DllCall("CloseHandle", "Ptr", hProc)
    return elevated != 0
}
MouseText() {
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my, &win)
    cls := "?"
    try cls := WinGetClass(win)
    return mx "," my "  over " cls
}

; Is the mouse over our tray icon? Explorer can fail to answer where the icon is while it's busy
; (e.g. animating a window minimizing): then the last known position is used instead of "no".
MouseOverTrayIcon() {
    global trayRect
    if (r := TrayIconRect())
        trayRect := r
    return MouseInRect(trayRect)
}

MouseInRect(r) {
    if !r
        return false
    CoordMode("Mouse", "Screen")
    MouseGetPos(&mx, &my)
    return mx >= r.left && mx < r.right && my >= r.top && my < r.bottom
}

; Drag a slider. The thumb follows the mouse pixel for pixel (the volume itself goes in whole
; steps), once per screen refresh: DwmFlush waits for the next one, so each update lands on a frame.
DragSlider(s) {
    global dragging := true
    pt := Buffer(8)
    MouseX() {                           ; the mouse's x in the panel, in real pixels
        DllCall("GetCursorPos", "Ptr", pt)
        DllCall("ScreenToClient", "Ptr", s.parent, "Ptr", pt)
        return NumGet(pt, 0, "Int")
    }
    ; Grabbed by the thumb: keep hold of it where it was grabbed. Clicked on the rail: centre it there.
    mx := MouseX(), thumbX := s.px + Round((s.pw - s.tw) * s.frac)
    grab := (mx >= thumbX && mx < thumbX + s.tw) ? mx - (thumbX + s.tw / 2) : 0
    lastX := ""
    try {
        Loop {
            if (mx != lastX) {
                lastX := mx
                frac := Min(Max((mx - grab - s.px - s.tw / 2) / (s.pw - s.tw), 0), 1)
                PlaceSlider(s, frac)
                v := Round(frac * 100)
                if (v != s.value) {
                    s.value := v, s.pct.Text := v
                    try s.onChange.Call(v)
                }
            }
            if !GetKeyState("LButton", "P")
                break
            WaitForFrame()
            Sleep(-1)                    ; let other messages through
            mx := MouseX()
        }
    }
    SetSlider(s, s.value)                ; settle the thumb on the value's own spot
    EndDrag(s.ding)                      ; main volume: ding on release, like Windows' flyout
}

; A drag has ended: show the volume on the tray (held back while dragging), maybe ding, and
; rebuild the panel if something asked for that meanwhile (see OpenFlyout).
EndDrag(ding) {
    global dragging := false, rebuildAfterDrag
    UpdateTray()
    if ding
        VolumeDing()
    if rebuildAfterDrag {
        rebuildAfterDrag := false
        if FlyoutVisible()
            SetTimer(OpenFlyout, -1)
    }
}

; Windows' "Default Beep" sound (the ding its volume flyout plays), at the new volume.
VolumeDing() => DllCall("MessageBeep", "UInt", 0)

; ---------- Master volume (default device) ----------

MasterChanged(v) {                       ; slider dragged (the slider has moved itself already)
    SetVolumeUnmuted(master.vol, v)
    SetSpeaker(master.glyph, v, 0)
}

ToggleMute(*) {
    if !master
        return
    ComCall(15, master.vol, "Int*", &muted := 0)          ; IAudioEndpointVolume::GetMute
    ComCall(14, master.vol, "Int", !muted, "Ptr", 0)       ; SetMute
    UpdateMaster()
}

; Show the real volume, or 0 while muted, and the matching speaker icon.
UpdateMaster() {
    if !master
        return
    muted := 0
    try ComCall(15, master.vol, "Int*", &muted)
    v := muted ? 0 : GetMasterVolume(master.vol)
    SetSlider(master.slider, v)
    SetSpeaker(master.glyph, v, muted)
    UpdateTray()
}

; Nudge the default device's volume (scroll wheel). Works with the flyout open or closed.
AdjustMaster(step) {
    ev := (master && FlyoutVisible()) ? master.vol : EndpointVolume(GetDefaultDevice())
    v := Min(Max(GetMasterVolume(ev) + step, 0), 100)
    ComCall(14, ev, "Int", 0, "Ptr", 0)                    ; unmute
    SetMasterVolume(ev, v / 100)
    RefreshVolume()
    return v
}

GetDefaultDevice() {
    ComCall(4, DeviceEnumerator(), "Int", 0, "Int", 1, "Ptr*", &dev := 0)   ; GetDefaultAudioEndpoint(eRender, eMultimedia)
    return ComValue(13, dev)
}

EndpointVolume(dev) {
    static IID_EPV := GUID("{5CDF2C82-841E-4546-9722-0CF74078229A}")
    ComCall(3, dev, "Ptr", IID_EPV, "UInt", 23, "Ptr", 0, "Ptr*", &p := 0)
    return ComValue(13, p)                                 ; IAudioEndpointVolume
}

; A device's volume as the panel and pop-up show it: 0 while muted.
ShownVolume(ev) {
    ComCall(15, ev, "Int*", &muted := 0)                   ; IAudioEndpointVolume::GetMute
    return muted ? 0 : GetMasterVolume(ev)
}

; Set a device's volume (0-100); changing the volume unmutes, like Windows.
SetVolumeUnmuted(ev, v) {
    ComCall(15, ev, "Int*", &muted := 0)
    if muted
        ComCall(14, ev, "Int", 0, "Ptr", 0)                ; SetMute
    SetMasterVolume(ev, v / 100)
}

GetMasterVolume(ev) {
    ComCall(9, ev, "Float*", &v := 0)                      ; GetMasterVolumeLevelScalar
    return Round(v * 100)
}

SetMasterVolume(ev, v) {
    ComCall(7, ev, "Float", v, "Ptr", 0)                   ; SetMasterVolumeLevelScalar
}

; Change the Windows default output device (IPolicyConfig, undocumented but long-standing).
SetDefaultDevice(id) {
    pc := ComObject("{870af99c-171d-4f9e-af0d-e63df40c2bc9}", "{f8679f50-850a-41cf-9c72-430f290290c8}")
    for role in [0, 1, 2]                                  ; console, multimedia, communications
        ComCall(13, pc, "WStr", id, "Int", role)           ; SetDefaultEndpoint
}

; ---------- Devices ----------

DeviceEnumerator(reset := false) {
    static e := 0
    if (reset || !e)
        e := ComObject("{BCDE0395-E52F-467C-8E3D-C4579291692E}", "{A95664D2-9614-4F35-A746-DE8DB63617E6}")
    return e
}

GetRenderDevices() {
    list := []
    ComCall(3, DeviceEnumerator(), "Int", 0, "UInt", 1, "Ptr*", &col := 0)   ; EnumAudioEndpoints(eRender, ACTIVE)
    col := ComValue(13, col)
    ComCall(3, col, "UInt*", &count := 0)
    Loop count {
        ComCall(4, col, "UInt", A_Index - 1, "Ptr*", &dev := 0)
        dev := ComValue(13, dev)
        list.Push({id: DeviceId(dev), name: DeviceName(dev), dev: dev})
    }
    return list
}

; The playback devices' ids in one string, to tell whether the set of devices has changed.
DeviceIdList(devices := 0) {
    s := ""
    try {
        for d in (devices || GetRenderDevices())
            s .= d.id "|"
    }
    return s
}

DeviceId(dev) {
    ComCall(5, dev, "Ptr*", &p := 0)   ; IMMDevice::GetId
    s := StrGet(p, "UTF-16")
    DllCall("ole32\CoTaskMemFree", "Ptr", p)
    return s
}

; prop 14 = full name ("Speakers (Realtek High Definition Audio)"), 2 = short name ("Speakers")
DeviceName(dev, prop := 14) {
    ComCall(4, dev, "UInt", 0, "Ptr*", &store := 0)   ; OpenPropertyStore(STGM_READ)
    store := ComValue(13, store)
    static key := GUID("{a45c254e-df1c-4efd-8020-67d146a850e0}", 20)   ; PROPERTYKEY: the GUID, then a number
    NumPut("UInt", prop, key, 16)                      ; PKEY_Device_FriendlyName / DeviceDesc
    pv := Buffer(A_PtrSize = 8 ? 24 : 16, 0)           ; PROPVARIANT
    ComCall(5, store, "Ptr", key, "Ptr", pv)           ; IPropertyStore::GetValue
    name := (NumGet(pv, 0, "UShort") = 31) ? StrGet(NumGet(pv, 8, "Ptr"), "UTF-16") : "(unknown device)"
    DllCall("ole32\PropVariantClear", "Ptr", pv)
    return name
}

; ---------- Apps (audio sessions) ----------

GetAudioApps(devices) {
    static IID_ASM2 := GUID("{77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F}")
    apps := Map()
    apps.CaseSense := false
    for d in devices {
        try {                                             ; a device that just went away: skip it
            ComCall(3, d.dev, "Ptr", IID_ASM2, "UInt", 23, "Ptr", 0, "Ptr*", &mgr := 0)
            mgr := ComValue(13, mgr)                      ; IAudioSessionManager2
            ComCall(5, mgr, "Ptr*", &sessions := 0)       ; GetSessionEnumerator
            sessions := ComValue(13, sessions)
            ComCall(3, sessions, "Int*", &n := 0)
        } catch
            continue
        Loop n {
            try {                                         ; a session that just ended: skip it
                ComCall(4, sessions, "Int", A_Index - 1, "Ptr*", &ctl := 0)
                ctl := ComValue(13, ctl)
                ctl2 := ComObjQuery(ctl, "{bfb7ff88-7239-4fc9-8fa2-07c950be9c6d}")   ; IAudioSessionControl2
                ComCall(3, ctl, "Int*", &state := 0)
                if (state = 2 || ComCall(15, ctl2) = 0)   ; expired, or the "System Sounds" session
                    continue
                ComCall(14, ctl2, "UInt*", &pid := 0)
                if !pid
                    continue
                exe := ProcessGetName(pid)
                vol := ComObjQuery(ctl, "{87CE5498-68D6-44E5-9215-6DA47EF883D8}")   ; ISimpleAudioVolume
            } catch
                continue
            if !apps.Has(exe) {
                path := ""
                try path := ProcessGetPath(pid)
                apps[exe] := {pids: [], vols: [], path: path, name: AppName(exe, path), started: 0}
            }
            app := apps[exe]
            if !HasValue(app.pids, pid) {             ; one process can have a session on each device
                app.pids.Push(pid)
                if (t := ProcStartTime(pid)) && (!app.started || t < app.started)
                    app.started := t                      ; its earliest sound process
            }
            if (state = 1)                            ; ...each with its own volume: keep them all,
                app.vols.InsertAt(1, vol)             ; the one playing right now first (it's the one shown)
            else
                app.vols.Push(vol)
        }
    }
    return apps
}

HasValue(arr, v) {
    for x in arr
        if (x = v)
            return true
    return false
}

; The apps as a list, the one whose sound process started last first. (Browsers like Firefox and
; Edge start a sound process when they first play something, so that's when they turn up.)
NewestFirst(apps) {
    list := []
    for , app in apps {
        i := list.Length + 1
        while (i > 1 && list[i - 1].started < app.started)
            i--
        list.InsertAt(i, app)
    }
    return list
}

; When a process started (a FILETIME number: bigger is later), or 0 if Windows won't say.
ProcStartTime(pid) {
    t := 0
    if (h := DllCall("OpenProcess", "UInt", 0x1000, "Int", 0, "UInt", pid, "Ptr")) {   ; PROCESS_QUERY_LIMITED_INFORMATION
        DllCall("GetProcessTimes", "Ptr", h, "Int64*", &t, "Int64*", &exitT := 0, "Int64*", &kernelT := 0, "Int64*", &userT := 0)
        DllCall("CloseHandle", "Ptr", h)
    }
    return t
}

GetAppVolume(app) => AppAsk(app, 4, "Float")              ; ISimpleAudioVolume::GetMasterVolume

SetAppVolume(app, v) {
    for vol in app.vols                  ; (each on its own, as in SetAppMute)
        try ComCall(3, vol, "Float", v, "Ptr", 0) ; ISimpleAudioVolume::SetMasterVolume
}

; ---------- Per-app routing (IAudioPolicyConfigFactory, undocumented) ----------

PolicyConfig(reset := false) {
    static factory := 0
    if reset
        factory := 0
    if factory
        return factory
    cls := "Windows.Media.Internal.AudioPolicyConfig"
    DllCall("combase\WindowsCreateString", "WStr", cls, "UInt", StrLen(cls), "Ptr*", &hs := 0, "HRESULT")
    ; IID changed in Windows 10 21H2; try the current one, then the older one.
    for iid in ["{ab3d4648-e242-459f-b02f-541c70306324}", "{2a59116d-6c4f-45e0-a74f-707e3fef9258}"] {
        hr := DllCall("combase\RoGetActivationFactory", "Ptr", hs, "Ptr", GUID(iid), "Ptr*", &p := 0, "Int")
        if (hr >= 0) {
            factory := ComValue(13, p)
            break
        }
    }
    DllCall("combase\WindowsDeleteString", "Ptr", hs)
    if !factory
        throw Error("Per-app audio routing isn't available on this Windows version.")
    return factory
}

SetAppDevice(pids, targetId, *) {
    hs := 0
    if (targetId != "") {
        s := "\\?\SWD#MMDEVAPI#" targetId "#{e6327cad-dcec-4949-ae8a-991e976a79d2}"
        DllCall("combase\WindowsCreateString", "WStr", s, "UInt", StrLen(s), "Ptr*", &hs, "HRESULT")
    }
    ok := true
    try {
        pc := PolicyConfig()
        for pid in pids
            for role in [1, 0]   ; eMultimedia, eConsole
                ComCall(25, pc, "UInt", pid, "Int", 0, "Int", role, "Ptr", hs)   ; SetPersistedDefaultAudioEndpoint
    } catch as e {
        ok := false
        MsgBox("Couldn't switch device:`n" e.Message, "AHK-Trumpet", "Icon!")
    }
    if hs
        DllCall("combase\WindowsDeleteString", "Ptr", hs)
    return ok
}

GetAppDevice(pid) {
    try ComCall(26, PolicyConfig(), "UInt", pid, "Int", 0, "Int", 1, "Ptr*", &hs := 0)   ; GetPersistedDefaultAudioEndpoint
    catch
        return ""
    if !hs
        return ""
    p := DllCall("combase\WindowsGetStringRawBuffer", "Ptr", hs, "UInt*", &len := 0, "Ptr")
    s := StrGet(p, len, "UTF-16")
    DllCall("combase\WindowsDeleteString", "Ptr", hs)
    return s
}

; ---------- Change notifications from Windows ----------
; Windows calls these on one of its own background threads, where AutoHotkey code must not run.
; So the callbacks are a few bytes of x64 machine code that only post a message to this script
; (PostMessage is safe from any thread); the script then handles it on its normal thread.

AudioEventMsg() => 0x8001                ; WM_APP + 1: volume or mute changed
DeviceEventMsg() => 0x8002               ; WM_APP + 2: devices or default device changed

StartAudioNotifications() {
    global audioNotify
    if (A_PtrSize != 8)                  ; the machine code below is 64-bit only
        return false
    try {
        code := DllCall("VirtualAlloc", "Ptr", 0, "UPtr", 128, "UInt", 0x3000, "UInt", 0x04, "Ptr")   ; read/write while it's filled in
        bytes := [
            ; 0  QueryInterface(this, riid, ppv): only IUnknown and our interface (IIDs stored in the object)
            0x48,0x8B,0x02,                 ; mov rax, [rdx]
            0x4C,0x8B,0x4A,0x08,            ; mov r9,  [rdx+8]
            0x48,0x3B,0x41,0x20,            ; cmp rax, [rcx+32]
            0x75,0x06,                      ; jne +6
            0x4C,0x3B,0x49,0x28,            ; cmp r9,  [rcx+40]
            0x74,0x0C,                      ; je ok
            0x48,0x3B,0x41,0x30,            ; cmp rax, [rcx+48]
            0x75,0x0C,                      ; jne fail
            0x4C,0x3B,0x49,0x38,            ; cmp r9,  [rcx+56]
            0x75,0x06,                      ; jne fail
            0x49,0x89,0x08,                 ; ok:   mov [r8], rcx
            0x33,0xC0,                      ;       xor eax, eax
            0xC3,                           ;       ret
            0x49,0xC7,0x00,0,0,0,0,         ; fail: mov qword [r8], 0
            0xB8,0x02,0x40,0x00,0x80,       ;       mov eax, E_NOINTERFACE
            0xC3,                           ;       ret
            ; 50  AddRef / Release: return 1 (the objects live as long as the script)
            0xB8,0x01,0x00,0x00,0x00, 0xC3,
            ; 56  notification: PostMessageW(this.hwnd, this.msg, 0, 0); return S_OK
            0x48,0x83,0xEC,0x28,            ; sub rsp, 40
            0x48,0x8B,0x41,0x08,            ; mov rax, [rcx+8]   (PostMessageW)
            0x48,0x8B,0x51,0x18,            ; mov rdx, [rcx+24]  (msg)
            0x48,0x8B,0x49,0x10,            ; mov rcx, [rcx+16]  (hwnd)
            0x45,0x33,0xC0,                 ; xor r8d, r8d
            0x45,0x33,0xC9,                 ; xor r9d, r9d
            0xFF,0xD0,                      ; call rax
            0x33,0xC0,                      ; xor eax, eax
            0x48,0x83,0xC4,0x28,            ; add rsp, 40
            0xC3,                           ; ret
            ; 87  ignored notification: return S_OK
            0x33,0xC0, 0xC3]
        for i, b in bytes
            NumPut("UChar", b, code, i - 1)
        ; Then run-only (never writable and runnable at once, which antivirus programs dislike).
        if !DllCall("VirtualProtect", "Ptr", code, "UPtr", 128, "UInt", 0x20, "UInt*", &oldProt := 0)   ; PAGE_EXECUTE_READ
            throw Error("VirtualProtect failed")
        DllCall("FlushInstructionCache", "Ptr", DllCall("GetCurrentProcess", "Ptr"), "Ptr", code, "UPtr", 128)
        qi := code, ref := code + 50, post := code + 56, ignore := code + 87

        ; vtables
        volVt := Buffer(4 * 8)                              ; IAudioEndpointVolumeCallback
        NumPut("Ptr", qi, "Ptr", ref, "Ptr", ref, "Ptr", post, volVt)
        devVt := Buffer(8 * 8)                              ; IMMNotificationClient
        NumPut("Ptr", qi, "Ptr", ref, "Ptr", ref
            , "Ptr", post, "Ptr", post, "Ptr", post, "Ptr", post   ; state changed, added, removed, default changed
            , "Ptr", ignore, devVt)                                 ; property changed (frequent, not needed)

        postMsg := DllCall("GetProcAddress", "Ptr", DllCall("GetModuleHandle", "Str", "user32", "Ptr"), "AStr", "PostMessageW", "Ptr")
        MakeObj(vt, msg, iid) {          ; [vtable][PostMessageW][hwnd][msg][IID_IUnknown][our IID]
            o := Buffer(64, 0)
            NumPut("Ptr", vt.Ptr, "Ptr", postMsg, "Ptr", A_ScriptHwnd, "Ptr", msg, o)
            DllCall("ole32\CLSIDFromString", "WStr", "{00000000-0000-0000-C000-000000000046}", "Ptr", o.Ptr + 32, "HRESULT")
            DllCall("ole32\CLSIDFromString", "WStr", iid, "Ptr", o.Ptr + 48, "HRESULT")
            return o
        }
        audioNotify := {code: code, volVt: volVt, devVt: devVt
            , volObj: MakeObj(volVt, AudioEventMsg(), "{657804FA-D6AD-4496-8A60-352752AF4F89}")
            , devObj: MakeObj(devVt, DeviceEventMsg(), "{7991EEC9-7E89-4D85-8390-6C703CEC60C0}")
            , watched: 0}

        OnMessage(AudioEventMsg(), OnAudioEvent)
        OnMessage(DeviceEventMsg(), OnDeviceEvent)
        RegisterAudioNotifications()
        return true
    } catch {
        audioNotify := 0
        return false
    }
}

; (Re)connect the callbacks: device changes on the device list, volume changes on the default device.
; Also called after "Reset audio devices" restarts the audio service.
RegisterAudioNotifications() {
    if !audioNotify
        return
    ComCall(6, DeviceEnumerator(), "Ptr", audioNotify.devObj.Ptr)   ; RegisterEndpointNotificationCallback
    WatchDefaultDevice()
}

; Move the volume callback to the current default device.
WatchDefaultDevice() {
    if !audioNotify
        return
    if audioNotify.watched
        try ComCall(4, audioNotify.watched, "Ptr", audioNotify.volObj.Ptr)   ; UnregisterControlChangeNotify
    audioNotify.watched := 0, id := ""
    try {
        def := GetDefaultDevice()
        id := DeviceId(def)
        ev := EndpointVolume(def)
        ComCall(3, ev, "Ptr", audioNotify.volObj.Ptr)                       ; RegisterControlChangeNotify
        audioNotify.watched := ev
    }
    UpdateTray()
    ; The panel is open and a device came, went, or became the default elsewhere (Settings, a
    ; headset plugged in, a screen's HDMI audio waking up): rebuild it so it shows the devices as
    ; they are now. (Only when something it shows really changed: Windows sends these freely.)
    if (!menuOpen && FlyoutVisible() && devView) {
        if (id != (master ? master.id : "") || DeviceIdList() != devView.ids)
            OpenFlyout()
    }
}

OnAudioEvent(*) {                        ; volume or mute changed (from anywhere)
    if !dragging                         ; (while dragging it's us: the drag updates everything when it ends)
        RefreshVolume()
    return 0
}

OnDeviceEvent(*) {                       ; device list or default device changed
    SetTimer(WatchDefaultDevice, -200)   ; these come in bursts; act once they settle
    return 0
}

; ---------- Helpers ----------

; Windows 10 adds a restarted program's tray icon on the left and forgets where you dragged it.
; This finds this script's button in the taskbar's icon strip and moves it to the right end.
; Explorer is a separate program, so its button data has to be read out of its memory.
MoveTrayIconRight() {
    if (A_PtrSize = 4 && A_Is64bitOS)                    ; 32-bit AutoHotkey can't read 64-bit Explorer
        return
    hProc := 0, remote := 0
    try {
        if !(tb := TrayToolbar())
            return
        hProc := DllCall("OpenProcess", "UInt", 0x438, "Int", 0, "UInt", WinGetPID("ahk_class Shell_TrayWnd"), "Ptr")
        remote := DllCall("VirtualAllocEx", "Ptr", hProc, "Ptr", 0, "UPtr", 64, "UInt", 0x1000, "UInt", 4, "Ptr")
        if !(hProc && remote)                            ; no way into Explorer's memory: leave the icon where it is
            throw Error("Can't reach Explorer's memory")
        count := SendMessage(0x418, 0, 0, tb)            ; TB_BUTTONCOUNT
        btn := Buffer(A_PtrSize = 8 ? 32 : 20, 0), td := Buffer(16, 0)
        Loop count {
            i := A_Index - 1
            SendMessage(0x417, i, remote, tb)            ; TB_GETBUTTON (written into Explorer's memory)
            DllCall("ReadProcessMemory", "Ptr", hProc, "Ptr", remote, "Ptr", btn, "UPtr", btn.Size, "Ptr", 0)
            data := NumGet(btn, A_PtrSize = 8 ? 16 : 12, "Ptr")   ; TBBUTTON.dwData: Explorer's record for the icon
            DllCall("ReadProcessMemory", "Ptr", hProc, "Ptr", data, "Ptr", td, "UPtr", A_PtrSize * 2, "Ptr", 0)
            if (NumGet(td, 0, "Ptr") = A_ScriptHwnd && NumGet(td, A_PtrSize, "UInt") = 1028) {   ; our window + icon ID
                if (i != count - 1)
                    SendMessage(0x452, i, count - 1, tb)  ; TB_MOVEBUTTON to the last (rightmost) spot
                break
            }
        }
    }
    if remote
        DllCall("VirtualFreeEx", "Ptr", hProc, "Ptr", remote, "UPtr", 0, "UInt", 0x8000)
    if hProc
        DllCall("CloseHandle", "Ptr", hProc)
}

; The taskbar's strip of visible tray icons (a toolbar control in Explorer), or 0.
TrayToolbar() {
    try {
        pager := ControlGetHwnd("SysPager1", "ahk_class Shell_TrayWnd")
        return DllCall("FindWindowEx", "Ptr", pager, "Ptr", 0, "Str", "ToolbarWindow32", "Ptr", 0, "Ptr")
    }
    return 0
}

; Moving from one tray icon's tooltip to the next, Windows shows the next one at once. Ours isn't
; Windows' tooltip, so after it Windows would wait the full delay for the next icon's. So while ours
; is up (and for a moment after the mouse leaves), the tray's tooltip delay is set to the short one
; Windows uses between tooltips; then it's put back. Nothing else about the tray is changed.
FastShellTips(on) {
    static tt := 0, saved := -1
    if on {
        SetTimer(RestoreShellTips, 0)
        if (saved >= 0 && tt = TrayTooltip())
            return                                   ; already short
        saved := -1
        if !(tt := TrayTooltip())
            return
        try {
            saved := SendMessage(0x415, 3, 0, tt, , , , , 300)           ; TTM_GETDELAYTIME: initial
            reshow := SendMessage(0x415, 1, 0, tt, , , , , 300)          ; ...and between tooltips
            SendMessage(0x403, 3, reshow, tt, , , , , 300)               ; TTM_SETDELAYTIME: initial := that
        } catch
            saved := -1
    } else if (saved >= 0) {
        try SendMessage(0x403, 3, saved, tt, , , , , 300)                ; put Windows' delay back
        saved := -1
    }
}
RestoreShellTips() => FastShellTips(false)

; Blur behind a window (undocumented SetWindowCompositionAttribute): 3 = plain blur, 4 = acrylic.
; Anything drawn in pure black shows the blur; lighter colours are added on top of it.
EnableAcrylic(hwnd) => SetAccent(hwnd, BACKDROP = "acrylic" ? 4 : 3, ACRYLIC_TINT)

; state: 2 = just the tint colour (with its see-through amount), 3 = blur, 4 = acrylic. tint: AABBGGRR.
SetAccent(hwnd, state, tint) {
    accent := Buffer(16, 0)                                   ; ACCENT_POLICY
    NumPut("Int", state, "Int", 2, "UInt", tint, "Int", 0, accent)
    data := Buffer(A_PtrSize * 3, 0)                         ; WINDOWCOMPOSITIONATTRIBDATA
    NumPut("Int", 19, data, 0)                                ; WCA_ACCENT_POLICY
    NumPut("Ptr", accent.Ptr, data, A_PtrSize)
    NumPut("UPtr", accent.Size, data, A_PtrSize * 2)
    return DllCall("SetWindowCompositionAttribute", "Ptr", hwnd, "Ptr", data)
}

;  Let Windows draw the panel's 1px border as usual, then draw over it in BORDER_CLR.
PaintBorder(wParam, lParam, msg, hwnd) {
    if (BORDER_CLR = "")
        return
    isPop := volPop && hwnd = volPop.gui.Hwnd
    if !(isPop || (flyout && hwnd = flyout.Hwnd))
        return
    r := DllCall("DefWindowProcW", "Ptr", hwnd, "UInt", msg, "Ptr", wParam, "Ptr", lParam, "Ptr")
    rc := Buffer(16)
    DllCall("GetWindowRect", "Ptr", hwnd, "Ptr", rc)
    NumPut("Int", NumGet(rc, 8, "Int") - NumGet(rc, 0, "Int"), "Int", NumGet(rc, 12, "Int") - NumGet(rc, 4, "Int"), rc, 8)
    NumPut("Int", 0, "Int", 0, rc, 0)
    br := DllCall("CreateSolidBrush", "UInt", ToRef(isPop ? POP_BORDER_CLR : BORDER_CLR), "Ptr")
    dc := DllCall("GetWindowDC", "Ptr", hwnd, "Ptr")
    DllCall("FrameRect", "Ptr", dc, "Ptr", rc, "Ptr", br)
    DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", dc)
    DllCall("DeleteObject", "Ptr", br)
    return r
}

; Is "Transparency effects" turned on in Windows settings?
TransparencyOn() {
    try return RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "EnableTransparency") != 0
    return true
}

; Friendly program name ("Google Chrome" instead of chrome.exe), read from the exe's
; version info. Falls back to the exe name if Windows won't tell us.
AppName(exe, path) {
    static cache := Map()
    if cache.Has(exe)
        return cache[exe]
    name := RegExReplace(exe, "i)\.exe$")
    try {
        size := DllCall("version\GetFileVersionInfoSizeW", "Str", path, "Ptr", 0, "UInt")
        if size {
            buf := Buffer(size)
            DllCall("version\GetFileVersionInfoW", "Str", path, "UInt", 0, "UInt", size, "Ptr", buf)
            lang := "040904b0"   ; US English, Unicode
            if DllCall("version\VerQueryValueW", "Ptr", buf, "Str", "\VarFileInfo\Translation", "Ptr*", &p := 0, "UInt*", &len := 0) && len >= 4
                lang := Format("{:04x}{:04x}", NumGet(p, 0, "UShort"), NumGet(p, 2, "UShort"))
            for field in ["FileDescription", "ProductName"] {
                if DllCall("version\VerQueryValueW", "Ptr", buf, "Str", "\StringFileInfo\" lang "\" field, "Ptr*", &p := 0, "UInt*", &len := 0) && len > 1 {
                    desc := Trim(StrGet(p, "UTF-16"))
                    if (desc != "") {
                        name := desc
                        break
                    }
                }
            }
        }
    }
    cache[exe] := name
    return name
}

; (Re)load the panel colours. On blur, each is drawn darker by what the blur behind it adds.
LoadColors() {
    global
    local c := USE_ACRYLIC ? LessBlur : ((x) => x)
    local acc3 := AccentColor(3), acc4 := AccentColor(4)   ; light shade, and the accent itself
    TASKBAR_LIGHT := TaskbarLight()
    TEXT2_CLR := c("A6A6A6"), LINE_CLR := c("3A3A3A")
    HOVER_CLR := c("353535")                              ; row highlight under the mouse
    TRACK_CLR := c("797979"), TRACK_HOVER_CLR := c("A5A5A5")   ; slider rail, normal / hovered
    THUMB_HOVER_CLR := c("F2F2F2")                        ; slider thumb when hovered
    ACCENT_CLR := c(acc3)                       ; slider fill: the lighter accent shade, like Windows
    THUMB_CLR := c(acc4)                        ; slider thumb: the accent colour itself
    ; the chosen device in the device list: 60% accent over the panel, as Windows draws it
    SEL_CLR := c(MixColor(USE_ACRYLIC ? BLUR_BASE : "1F1F1F", acc4, 0.6))
    BORDER_RAW := ACCENT_BORDER ? BorderAccent() : ""     ; border: Windows' title-bar accent
    BORDER_CLR := BORDER_RAW = "" ? "" : c(BORDER_RAW)
    ; the scroll pop-up: the same, or the real colours if it isn't blurred
    local pc := PopBlurred() ? c : ((x) => ShiftColor(x, "1F1F1F", -1))   ; solid: drawn over a plain 1F1F1F tint
    POP_BG := "000000"
    POP_TRACK_CLR := pc("797979"), POP_FILL_CLR := pc(acc3), POP_THUMB_CLR := pc(acc4)
    POP_BORDER_CLR := BORDER_RAW = "" ? "" : pc(BORDER_RAW)
}

PopBlurred() => USE_ACRYLIC && POP_BLUR

; Everything LoadColors sets, in one string, to tell whether anything changed.
ColorSig() => TASKBAR_LIGHT TEXT2_CLR LINE_CLR HOVER_CLR TRACK_CLR TRACK_HOVER_CLR THUMB_HOVER_CLR ACCENT_CLR
    . THUMB_CLR SEL_CLR BORDER_CLR POP_TRACK_CLR POP_FILL_CLR POP_THUMB_CLR POP_BORDER_CLR

; What the blur adds behind the panel: the tint, plus the little of the wallpaper it lets through.
; WALL_GREY is how bright the blurred wallpaper is taken to be (40: dark, measured from yours).
BlurBase() {
    a := (ACRYLIC_TINT >> 24) / 255, out := 0
    Loop 3 {
        sh := (A_Index - 1) * 8
        out |= Round(a * ((ACRYLIC_TINT >> sh) & 0xFF) + (1 - a) * WALL_GREY) << (16 - sh)   ; tint is BGR, result RGB
    }
    return Format("{:06X}", out)
}

; Windows' accent colour changed (new wallpaper, or Settings): reload the colours, rebuild the pop-up,
; and redraw the panel if it's open. Waits a moment, as Windows sends several of these in a row.
OnAccentChange(wParam, lParam, msg, *) {
    if (msg = 0x1A && !(lParam && StrGet(lParam) = "ImmersiveColorSet"))
        return
    SetTimer(ApplyAccent, -700)
}

ApplyAccent() {
    global volPop
    old := ColorSig()
    LoadColors()
    if (ColorSig() = old)                ; Windows sends these freely (e.g. a wallpaper slideshow): nothing new
        return
    RetireBitmaps()                      ; thumbs and speakers get redrawn in the new colours
    UpdateTray()                         ; the taskbar may have gone light / dark too
    if volPop {
        SetTimer(VolPopupTick, 0)
        volPop.fadeAt := 0                 ; stops a fade that's running (FadeOut checks this)
        volPop.gui.Destroy(), volPop.fade.gui.Destroy()
        volPop := 0
    }
    if FlyoutVisible()
        OpenFlyout()
}

; The colour Windows 10 draws title bars and window borders in (AccentColorMenu, stored as AABBGGRR).
BorderAccent() {
    v := ""
    try v := RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent", "AccentColorMenu")
    if (v = "")
        try v := RegRead("HKCU\Software\Microsoft\Windows\DWM", "AccentColor")
    if (v = "")
        return "005FB8"
    return BgrToHex(v)
}

; A colour minus what the blur adds behind it (see BLUR_BASE), and the reverse.
LessBlur(hex) => ShiftColor(hex, BLUR_BASE, -1)
AddBlur(hex) => ShiftColor(hex, BLUR_BASE, 1)
ShiftColor(a, b, sign) {
    a := Integer("0x" a), b := Integer("0x" b), out := 0
    Loop 3 {
        sh := (A_Index - 1) * 8
        out |= Max(0, Min(255, ((a >> sh) & 0xFF) + sign * ((b >> sh) & 0xFF))) << sh
    }
    return Format("{:06X}", out)
}

; Blend two RRGGBB colours: t = 0 gives a, t = 1 gives b.
MixColor(a, b, t) {
    a := Integer("0x" a), b := Integer("0x" b), out := 0
    Loop 3 {
        sh := (A_Index - 1) * 8, x := (a >> sh) & 0xFF
        out |= Round(x + (((b >> sh) & 0xFF) - x) * t) << sh
    }
    return Format("{:06X}", out)
}

; Windows accent color as RRGGBB, from the 8-shade accent palette (lightest first): 3 is the
; lighter shade the dark flyout uses for the slider fill, 4 is the accent color itself.
; Falls back to the plain accent color.
AccentColor(n := 4) {
    try {
        pal := RegRead("HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Accent", "AccentPalette")
        if (StrLen(pal) >= n * 8)
            return SubStr(pal, (n - 1) * 8 + 1, 6)    ; R G B A per shade
    }
    try {
        c := RegRead("HKCU\Software\Microsoft\Windows\DWM", "AccentColor")   ; stored as AABBGGRR
        return BgrToHex(c)
    }
    return "0078D7"
}

; Dark popup menus (device menu and the right-click tray menu). Windows 10 1903 or later.
EnableDarkMenus() {
    try {
        if (StrSplit(A_OSVersion, ".")[3] < 18362)
            return
        h := DllCall("LoadLibrary", "Str", "uxtheme.dll", "Ptr")
        DllCall(DllCall("GetProcAddress", "Ptr", h, "Ptr", 135, "Ptr"), "Int", 2)   ; SetPreferredAppMode(ForceDark)
        DllCall(DllCall("GetProcAddress", "Ptr", h, "Ptr", 136, "Ptr"))             ; FlushMenuThemes
    }
}

; Colour formats: "RRGGBB" text <-> Windows' 0xBBGGRR numbers (COLORREF, and the registry's AABBGGRR).
ToRef(hex) => (c := Integer("0x" hex), ((c & 0xFF) << 16) | (c & 0xFF00) | ((c >> 16) & 0xFF))
BgrToHex(v) => Format("{:02X}{:02X}{:02X}", v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF)

GUID(str, size := 16) {                 ; size: room for more after it (e.g. a PROPERTYKEY's number)
    buf := Buffer(size, 0)
    DllCall("ole32\CLSIDFromString", "WStr", str, "Ptr", buf, "HRESULT")
    return buf
}

Lbl(s) => StrReplace(s, "&", "&&")   ; keep "&" from turning into a menu accelerator
