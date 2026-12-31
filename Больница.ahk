#Requires AutoHotkey v2.0
#SingleInstance Force

global IniPath        := A_ScriptDir "\settings.ini"
global SavePathPMP    := IniRead(IniPath, "Settings", "SavePathPMP", "")
global SavePathPills  := IniRead(IniPath, "Settings", "SavePathPills", "")
global EnablePMP      := Integer(IniRead(IniPath, "Settings", "EnablePMP", "1"))
global EnablePills    := Integer(IniRead(IniPath, "Settings", "EnablePills", "1"))
global TmpPng         := A_Temp "\ahk_ocr_tmp.png"
global OutFile        := A_Temp "\ahk_ocr_out.txt"
global Ps1Path        := A_Temp "\ahk_ocr_check.ps1"
global CheckInterval  := 1500   ; интервал проверки, мс
global CooldownMs     := 5000   ; пауза между срабатываниями одного типа

global WinIds := []
global WinTitles := []
global SelectedHwnd := 0
global Monitoring := false
global LastTriggerPMP := 0
global LastTriggerPills := 0
global CounterPMP := 0
global CounterPills := 0
global Busy := false
global myGui, lb, sb, lblPathPMP, lblPathPills, chkPMP, chkPills

WriteOcrScript()
RefreshWindowList()
CreateGui()

; ============================================================
;  PowerShell OCR (ASCII, русские буквы через \uXXXX)
; ============================================================
WriteOcrScript() {
    global Ps1Path
    try FileDelete(Ps1Path)
    f := FileOpen(Ps1Path, "w", "UTF-8-RAW")

    f.WriteLine('param([int]$x, [int]$y, [int]$w, [int]$h, [string]$tmpFile, [string]$outFile)')
    f.WriteLine('Add-Type -AssemblyName System.Drawing')
    f.WriteLine('Add-Type -AssemblyName System.Windows.Forms')
    f.WriteLine('if (Test-Path $tmpFile) { Remove-Item $tmpFile -Force -ErrorAction SilentlyContinue }')
    f.WriteLine('try {')
    f.WriteLine('    $bmp = New-Object System.Drawing.Bitmap($w, $h)')
    f.WriteLine('    $g = [System.Drawing.Graphics]::FromImage($bmp)')
    f.WriteLine('    $g.CopyFromScreen($x, $y, 0, 0, $bmp.Size)')
    f.WriteLine('    $g.Dispose()')
    f.WriteLine('    $bmp.Save($tmpFile, [System.Drawing.Imaging.ImageFormat]::Png)')
    f.WriteLine('    $ocrFile = $tmpFile')
    f.WriteLine('    $maxDim = [Math]::Max($w, $h)')
    f.WriteLine('    if ($maxDim -gt 2400) {')
    f.WriteLine('        $ratio = 2400.0 / $maxDim')
    f.WriteLine('        $nw = [int]($w * $ratio)')
    f.WriteLine('        $nh = [int]($h * $ratio)')
    f.WriteLine('        $ocrFile = $tmpFile + ".small.png"')
    f.WriteLine('        if (Test-Path $ocrFile) { Remove-Item $ocrFile -Force -ErrorAction SilentlyContinue }')
    f.WriteLine('        $small = New-Object System.Drawing.Bitmap($nw, $nh)')
    f.WriteLine('        $gs = [System.Drawing.Graphics]::FromImage($small)')
    f.WriteLine('        $gs.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic')
    f.WriteLine('        $gs.DrawImage($bmp, 0, 0, $nw, $nh)')
    f.WriteLine('        $gs.Dispose()')
    f.WriteLine('        $small.Save($ocrFile, [System.Drawing.Imaging.ImageFormat]::Png)')
    f.WriteLine('        $small.Dispose()')
    f.WriteLine('    }')
    f.WriteLine('    $bmp.Dispose()')
    f.WriteLine('} catch {')
    f.WriteLine('    [System.IO.File]::WriteAllText($outFile, "ERR_CAPTURE")')
    f.WriteLine('    exit')
    f.WriteLine('}')
    f.WriteLine('Add-Type -AssemblyName System.Runtime.WindowsRuntime')
    f.WriteLine('$null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType=WindowsRuntime]')
    f.WriteLine('$null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType=WindowsRuntime]')
    f.WriteLine('$null = [Windows.Graphics.Imaging.SoftwareBitmap, Windows.Foundation, ContentType=WindowsRuntime]')
    f.WriteLine('$null = [Windows.Storage.StorageFile, Windows.Foundation, ContentType=WindowsRuntime]')
    f.WriteLine('$null = [Windows.Storage.Streams.IRandomAccessStream, Windows.Foundation, ContentType=WindowsRuntime]')
    f.WriteLine('$null = [Windows.Globalization.Language, Windows.Foundation, ContentType=WindowsRuntime]')
    f.WriteLine('$opName = "IAsyncOperation" + [char]96 + "1"')
    f.WriteLine('$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq "AsTask" -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq $opName })[0]')
    f.WriteLine('function Await($WinRtTask, $ResultType) {')
    f.WriteLine('    $asTask = $asTaskGeneric.MakeGenericMethod($ResultType)')
    f.WriteLine('    $netTask = $asTask.Invoke($null, @($WinRtTask))')
    f.WriteLine('    $netTask.Wait(-1) | Out-Null')
    f.WriteLine('    $netTask.Result')
    f.WriteLine('}')
    f.WriteLine('$lang = [Windows.Globalization.Language]::new("ru-RU")')
    f.WriteLine('$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($lang)')
    f.WriteLine('if ($null -eq $engine) { $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages() }')
    f.WriteLine('if ($null -eq $engine) { [System.IO.File]::WriteAllText($outFile, "NO_OCR"); exit }')
    f.WriteLine('try {')
    f.WriteLine('    $file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($ocrFile)) ([Windows.Storage.StorageFile])')
    f.WriteLine('    $stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])')
    f.WriteLine('    $decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])')
    f.WriteLine('    $softwareBitmap = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])')
    f.WriteLine('    $ocrResult = Await ($engine.RecognizeAsync($softwareBitmap)) ([Windows.Media.Ocr.OcrResult])')
    f.WriteLine('    $text = $ocrResult.Text')
    f.WriteLine('    $stream.Dispose()')
    f.WriteLine('} catch {')
    f.WriteLine('    if ($ocrFile -ne $tmpFile -and (Test-Path $ocrFile)) { Remove-Item $ocrFile -Force -ErrorAction SilentlyContinue }')
    f.WriteLine('    [System.IO.File]::WriteAllText($outFile, "ERR_OCR")')
    f.WriteLine('    exit')
    f.WriteLine('}')
    f.WriteLine('if ($ocrFile -ne $tmpFile -and (Test-Path $ocrFile)) { Remove-Item $ocrFile -Force -ErrorAction SilentlyContinue }')
    f.WriteLine('$clean = ($text -replace "[^\p{L}]","").ToLower()')
    f.WriteLine('$pmpPattern = [regex]::Unescape("[\u0440p][\u0435e][\u0430a][\u043dh][\u0438u][\u043cm][\u0438u][\u0440p][\u043eo][\u0432b][\u0430a][\u043bl][\u0438u]")')
    f.WriteLine('$pillsPattern = [regex]::Unescape("[\u0432b][\u044by][\u043bl][\u0435e][\u0447][\u0438u][\u043bl][\u0438u]")')
    f.WriteLine('$foundPMP = ($clean -match $pmpPattern)')
    f.WriteLine('$foundPills = ($clean -match $pillsPattern)')
    f.WriteLine('if ($foundPMP -and $foundPills) {')
    f.WriteLine('    [System.IO.File]::WriteAllText($outFile, "BOTH")')
    f.WriteLine('} elseif ($foundPMP) {')
    f.WriteLine('    [System.IO.File]::WriteAllText($outFile, "PMP")')
    f.WriteLine('} elseif ($foundPills) {')
    f.WriteLine('    [System.IO.File]::WriteAllText($outFile, "PILLS")')
    f.WriteLine('} else {')
    f.WriteLine('    $show = ($text -replace "[\r\n]+"," ").Trim()')
    f.WriteLine('    if ($show.Length -gt 300) { $show = $show.Substring(0,300) }')
    f.WriteLine('    [System.IO.File]::WriteAllText($outFile, "NOTFOUND" + [char]10 + $show)')
    f.WriteLine('}')
    f.Close()
}

; ============================================================
;  GUI
; ============================================================
CreateGui() {
    global myGui, lb, sb, lblPathPMP, lblPathPills, chkPMP, chkPills
    global SavePathPMP, SavePathPills, EnablePMP, EnablePills

    myGui := Gui(, "Монитор окон — Больница (OCR)")
    myGui.SetFont("s10")

    myGui.AddText("x10 y10", "Выберите окно для мониторинга:")
    lb := myGui.AddListBox("x10 y30 w620 h220")

    btnStart     := myGui.AddButton("x10  y260 w130 h30", "Начать")
    btnStop      := myGui.AddButton("x150 y260 w110 h30", "Стоп")
    btnRefresh   := myGui.AddButton("x270 y260 w100 h30", "Обновить")
    btnOpenPMP   := myGui.AddButton("x380 y260 w110 h30", "Открыть ПМП")
    btnOpenPills := myGui.AddButton("x500 y260 w130 h30", "Открыть Таблетки")

    btnPathPMP := myGui.AddButton("x10  y300 w200 h30", "Папка ПМП...")
    pmpText := (SavePathPMP = "") ? "(не выбрана)" : SavePathPMP
    lblPathPMP := myGui.AddText("x220 y305 w420", "ПМП: " pmpText)

    btnPathPills := myGui.AddButton("x10  y340 w200 h30", "Папка Таблетки...")
    pillsText := (SavePathPills = "") ? "(не выбрана)" : SavePathPills
    lblPathPills := myGui.AddText("x220 y345 w420", "Таблетки: " pillsText)

    chkPMP := myGui.AddCheckbox("x10 y380 w300", "Включить ПМП")
    chkPMP.Value := EnablePMP
    chkPills := myGui.AddCheckbox("x320 y380 w300", "Включить Таблетки")
    chkPills.Value := EnablePills

    myGui.AddText("x10 y415 w620", "Проверяется только активное (на переднем плане) выбранное окно")

    sb := myGui.AddStatusBar(, "Готов")

    btnStart.OnEvent("Click", StartMonitor)
    btnStop.OnEvent("Click", StopMonitor)
    btnRefresh.OnEvent("Click", RefreshList)
    btnOpenPMP.OnEvent("Click", (*) => OpenFolder("PMP"))
    btnOpenPills.OnEvent("Click", (*) => OpenFolder("PILLS"))
    btnPathPMP.OnEvent("Click", (*) => SelectFolder("PMP"))
    btnPathPills.OnEvent("Click", (*) => SelectFolder("PILLS"))
    chkPMP.OnEvent("Click", (*) => SaveEnable())
    chkPills.OnEvent("Click", (*) => SaveEnable())
    myGui.OnEvent("Close", (*) => ExitApp())

    A_TrayMenu.Add("Показать окно", (*) => RestoreGui())
    A_TrayMenu.Default := "Показать окно"

    UpdateListBox()
    myGui.Show("w640 h460")
}

RestoreGui() {
    global myGui
    myGui.Restore()
    myGui.Show()
}

SelectFolder(which) {
    global SavePathPMP, SavePathPills, lblPathPMP, lblPathPills, sb, IniPath

    if (which = "PMP") {
        startDir := DirExist(SavePathPMP) ? SavePathPMP : ""
        selected := DirSelect(startDir, 3, "Выберите папку для скриншотов ПМП")
        if (selected != "") {
            SavePathPMP := selected
            if !DirExist(SavePathPMP)
                DirCreate(SavePathPMP)
            IniWrite(SavePathPMP, IniPath, "Settings", "SavePathPMP")
            lblPathPMP.Text := "ПМП: " SavePathPMP
            sb.SetText("ПМП: " SavePathPMP)
        }
    } else {
        startDir := DirExist(SavePathPills) ? SavePathPills : ""
        selected := DirSelect(startDir, 3, "Выберите папку для скриншотов Таблеток")
        if (selected != "") {
            SavePathPills := selected
            if !DirExist(SavePathPills)
                DirCreate(SavePathPills)
            IniWrite(SavePathPills, IniPath, "Settings", "SavePathPills")
            lblPathPills.Text := "Таблетки: " SavePathPills
            sb.SetText("Таблетки: " SavePathPills)
        }
    }
}

SaveEnable() {
    global chkPMP, chkPills, EnablePMP, EnablePills, IniPath
    EnablePMP := chkPMP.Value
    EnablePills := chkPills.Value
    IniWrite(EnablePMP, IniPath, "Settings", "EnablePMP")
    IniWrite(EnablePills, IniPath, "Settings", "EnablePills")
}

OpenFolder(which) {
    global SavePathPMP, SavePathPills
    path := (which = "PMP") ? SavePathPMP : SavePathPills
    if (path = "" || !DirExist(path)) {
        MsgBox("Сначала выберите папку для " (which = "PMP" ? "ПМП" : "Таблеток") "!", "Папка не выбрана", "Icon!")
        return
    }
    Run(path)
}

UpdateListBox() {
    global lb, WinTitles
    lb.Delete()
    if (WinTitles.Length > 0)
        lb.Add(WinTitles)
}

RefreshWindowList() {
    global WinIds, WinTitles, myGui
    WinIds := []
    WinTitles := []

    myHwnd := IsSet(myGui) ? myGui.Hwnd : 0

    ids := WinGetList()
    for hwnd in ids {
        if (hwnd = myHwnd)
            continue
        style := WinGetStyle(hwnd)
        if !(style & 0x10000000)
            continue
        title := WinGetTitle(hwnd)
        if (title = "" || title = "Program Manager")
            continue
        WinIds.Push(hwnd)
        WinTitles.Push(title)
    }
}

RefreshList(*) {
    RefreshWindowList()
    UpdateListBox()
    sb.SetText("Список окон обновлён")
}

; ============================================================
;  Управление
; ============================================================
StartMonitor(*) {
    global WinIds, WinTitles, SelectedHwnd, Monitoring, sb, lb, myGui
    global LastTriggerPMP, LastTriggerPills, Busy
    global EnablePMP, EnablePills, SavePathPMP, SavePathPills

    idx := lb.Value
    if (idx = 0 || idx > WinIds.Length) {
        MsgBox("Сначала выберите окно из списка!", "Ошибка", "Icon!")
        return
    }

    pmpReady   := EnablePMP   && SavePathPMP   != ""
    pillsReady := EnablePills && SavePathPills != ""
    if (!pmpReady && !pillsReady) {
        MsgBox("Включите хотя бы один тип и выберите для него папку!", "Не настроено", "Icon!")
        return
    }

    if (pmpReady && !DirExist(SavePathPMP)) {
        try DirCreate(SavePathPMP)
        catch {
            MsgBox("Не удалось создать папку ПМП:`n" SavePathPMP, "Ошибка", "Icon!")
            return
        }
    }
    if (pillsReady && !DirExist(SavePathPills)) {
        try DirCreate(SavePathPills)
        catch {
            MsgBox("Не удалось создать папку Таблеток:`n" SavePathPills, "Ошибка", "Icon!")
            return
        }
    }

    SelectedHwnd := WinIds[idx]
    Monitoring := true
    LastTriggerPMP := 0
    LastTriggerPills := 0
    Busy := false
    sb.SetText("Мониторинг: " WinTitles[idx])
    myGui.Minimize()
    SetTimer(CheckLoop, CheckInterval)
}

StopMonitor(*) {
    global Monitoring, sb
    Monitoring := false
    SetTimer(CheckLoop, 0)
    sb.SetText("Остановлено")
    RestoreGui()
}

CheckLoop() {
    global Busy
    if Busy
        return
    Busy := true
    RunCheck()
    Busy := false
}

; ============================================================
;  Проверка
; ============================================================
RunCheck() {
    global Monitoring, SelectedHwnd, LastTriggerPMP, LastTriggerPills
    global CooldownMs, SavePathPMP, SavePathPills, TmpPng, OutFile, Ps1Path, sb
    global EnablePMP, EnablePills

    if !Monitoring
        return

    if !WinExist(SelectedHwnd) {
        Monitoring := false
        SetTimer(CheckLoop, 0)
        sb.SetText("Окно закрыто")
        RestoreGui()
        return
    }

    if !WinActive("ahk_id " SelectedHwnd) {
        sb.SetText("Ожидание активности выбранного окна...")
        return
    }

    if (WinGetMinMax(SelectedHwnd) = -1)
        return

    pmpReady   := EnablePMP   && SavePathPMP   != "" && DirExist(SavePathPMP)
    pillsReady := EnablePills && SavePathPills != "" && DirExist(SavePathPills)
    if (!pmpReady && !pillsReady)
        return

    try {
        WinGetPos(&wx, &wy, &ww, &wh, SelectedHwnd)
    } catch {
        return
    }

    if (ww <= 0 || wh <= 0)
        return

    x1 := Max(wx, 0)
    y1 := Max(wy, 0)
    x2 := Min(wx + ww, A_ScreenWidth)
    y2 := Min(wy + wh, A_ScreenHeight)
    w := x2 - x1
    h := y2 - y1
    if (w <= 0 || h <= 0)
        return

    if FileExist(OutFile)
        try FileDelete(OutFile)

    cmd := 'powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' Ps1Path '" ' x1 ' ' y1 ' ' w ' ' h ' "' TmpPng '" "' OutFile '"'
    try {
        shell := ComObject("WScript.Shell")
        shell.Run(cmd, 0, true)
    } catch {
        return
    }

    out := ""
    if FileExist(OutFile) {
        try out := Trim(FileRead(OutFile, "UTF-8"))
    }

    if (out = "") {
        sb.SetText("OCR не дал результата")
        return
    }

    parts := StrSplit(out, "`n", "`r")
    firstLine := parts.Length ? parts[1] : ""
    ocrText := (parts.Length >= 2) ? parts[2] : ""

    if (firstLine = "NO_OCR") {
        Monitoring := false
        SetTimer(CheckLoop, 0)
        RestoreGui()
        MsgBox("В Windows не установлен OCR для русского языка.`n`nПараметры -> Время и язык -> Язык и регион -> Русский -> Языковые параметры -> Распознавание текста.", "OCR не найден", "Icon!")
        return
    }

    if (firstLine = "ERR_CAPTURE" || firstLine = "ERR_OCR") {
        sb.SetText("Ошибка OCR: " firstLine)
        return
    }

    if (firstLine = "PMP" || firstLine = "BOTH")
        HandleFound("PMP")
    if (firstLine = "PILLS" || firstLine = "BOTH")
        HandleFound("PILLS")

    if (firstLine = "NOTFOUND")
        sb.SetText("OCR: " SubStr(ocrText, 1, 90))
}

HandleFound(which) {
    global EnablePMP, EnablePills, SavePathPMP, SavePathPills
    global LastTriggerPMP, LastTriggerPills, CounterPMP, CounterPills
    global CooldownMs, TmpPng, sb

    if (which = "PMP") {
        if (!EnablePMP || SavePathPMP = "" || !DirExist(SavePathPMP))
            return
        if (A_TickCount - LastTriggerPMP < CooldownMs)
            return
        LastTriggerPMP := A_TickCount
        CounterPMP++
        ts := FormatTime(, "yyyyMMdd_HHmmss")
        saveFile := SavePathPMP "\reanim_" ts "_" CounterPMP ".png"
        try FileCopy(TmpPng, saveFile, true)
        sb.SetText("ПМП: " saveFile)
    } else {
        if (!EnablePills || SavePathPills = "" || !DirExist(SavePathPills))
            return
        if (A_TickCount - LastTriggerPills < CooldownMs)
            return
        LastTriggerPills := A_TickCount
        CounterPills++
        ts := FormatTime(, "yyyyMMdd_HHmmss")
        saveFile := SavePathPills "\pills_" ts "_" CounterPills ".png"
        try FileCopy(TmpPng, saveFile, true)
        sb.SetText("Таблетки: " saveFile)
    }
}