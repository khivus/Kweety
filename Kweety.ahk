#Requires AutoHotkey v2.0
#SingleInstance Force
#ClipboardTimeout 250
;@Ahk2Exe-SetName Kweety
;@Ahk2Exe-SetDescription Kweety - text expansion
;@Ahk2Exe-SetVersion 0.6.1
#Include lib\Core.ahk
#Include lib\Paste.ahk
#Include lib\Startup.ahk
#Include lib\TextTools.ahk
#Include lib\Punto.ahk
#Include lib\Rich.ahk
#Include lib\Shortcut.ahk
#Include lib\HotkeySettings.ahk
#Include lib\Layout.ahk
#Include lib\InputLanguage.ahk

SetWorkingDir(A_ScriptDir)
SendMode("Input")
; SendInput can fall back to SendEvent when another AHK keyboard hook is present.
SetKeyDelay(-1, -1)
SetTitleMatchMode(2)
try {
    app := KweetyApp()
    if A_Args.Length && A_Args[1] = "--smoke-test"
        app.SmokeTest()
} catch as err {
    if A_Args.Length && A_Args[1] = "--smoke-test"
        FileAppend(err.Message "`n" err.Stack "`n", "**", "UTF-8")
    else
        MsgBox("Не удалось запустить Kweety.`n`n" err.Message, "Kweety", "Iconx")
    ExitApp(1)
}
if A_Args.Length && A_Args[1] = "--smoke-test" {
    FileAppend("Startup and hotstring registration OK`n", "*", "UTF-8")
    ExitApp(0)
}
if !(A_Args.Length && A_Args[1] = "--background")
    app.Show()

class KweetyApp {
    __New() {
        this.Testing := A_Args.Length && A_Args[1] = "--smoke-test"
        this.Path := this.Testing ? (A_Args.Length >= 2 ? A_Args[2] : "") : A_AppData "\Kweety\settings.ini"
        reset := this.Testing ? (A_Args.Length >= 3 && A_Args[3] = "--reset-config")
            : (A_Args.Length && A_Args[1] = "--reset-config")
        this.Paste := KweetyPaste()
        this.InputLanguage := KweetyInputLanguage()
        this.History := false
        this.AlternateHistory := KweetyHistory(false)
        OnExit((*) => (this.Paste.Restore(), 0))
        this.Registered := []
        this.FeatureKeys := []
        this.AlternateKeys := []
        this.VisibleItemIndices := Map()
        this.RichEditor := false
        this.CachedWindow := 0
        if !this.Testing
            this.History := KweetyHistory()
        this.Startup := KweetyStartup()
        ; Follow an explicitly enabled startup setting when the EXE is updated/moved.
        if !this.Testing && this.Startup.IsEnabled() {
            try this.Startup.SetEnabled(true)
            catch as err
                MsgBox("Не удалось обновить путь автозапуска.`n`n" err.Message, "Kweety", "Icon!")
        }
        this.Condition := (*) => this.Allowed()
        this.EditorCondition := (*) => this.EditorFocused()
        this.AlternateCondition := (*) => this.Config.Enabled && (this.EditorFocused() || this.Allowed())
        this.BuildGui()
        HotIf(this.EditorCondition)
        for key, action in Map(
            "^a", (*) => this.RichEditor.Select(0, -1),
            "^c", (*) => this.RichEditor.Copy(),
            "^x", (*) => this.RichEditor.Cut(),
            "^v", (*) => this.PasteSystem(),
            "^z", (*) => this.RichEditor.Undo(),
            "^+z", (*) => this.RichEditor.Redo(),
            "^y", (*) => this.RichEditor.Redo(),
            "^b", (*) => this.EditorFormat(this.RichEditor, "bold"),
            "^i", (*) => this.EditorFormat(this.RichEditor, "italic"),
            "^u", (*) => this.EditorFormat(this.RichEditor, "underline"),
            "^k", (*) => this.AddLink(this.RichEditor.Control.Gui, this.RichEditor))
            Hotkey(KweetyShortcut.Binding(key), action)
        HotIf()
        ; The hook handles physical Ctrl+V while Kweety owns the staged clipboard.
        HotIf((*) => this.Paste.HasStagedClipboard())
        Hotkey(KweetyShortcut.Binding("^v"), (*) => this.PasteSystem())
        HotIf()
        recovery := this.LoadStartupConfig(reset)
        this.ResetOptions()
        this.Refresh()
        A_TrayMenu.Delete()
        A_TrayMenu.Add("Открыть Kweety", (*) => this.Show())
        this.TrayLabel := "Состояние замены"
        A_TrayMenu.Add(this.TrayLabel, (*) => this.Toggle())
        A_TrayMenu.Add()
        A_TrayMenu.Add("Перезапустить Kweety", (*) => this.CloseOptions(false, true))
        A_TrayMenu.Add("Выход", (*) => this.CloseOptions(true))
        A_TrayMenu.Default := "Открыть Kweety"
        if !A_IsCompiled && FileExist(A_ScriptDir "\assets\Kweety.ico")
            TraySetIcon(A_ScriptDir "\assets\Kweety.ico")
        this.UpdateTray()
        if recovery != "" {
            if this.Testing
                FileAppend(recovery "`n", "*", "UTF-8")
            else
                MsgBox(recovery, "Kweety — сброс настроек", "Icon!")
        }
    }

    LoadStartupConfig(reset) {
        message := "Запрошен сброс настроек."
        if !reset {
            try {
                this.Config := this.Path = "" ? KweetyStore.Defaults() : KweetyStore.Load(this.Path)
                this.Apply()
                return ""
            } catch as err {
                message := "Не удалось применить настройки:`n" err.Message "`n`nФайл: " this.Path
            }
        }
        this.Config := KweetyStore.Defaults()
        this.Apply()
        message .= "`n`nKweety запущен с настройками по умолчанию."
        try {
            archive := KweetyStore.ArchiveForReset(this.Path)
            if archive != ""
                message .= "`nПрежние настройки и шаблоны сохранены:`n" archive
        } catch as err {
            message .= "`nНе удалось переместить прежний файл настроек:`n" err.Message
        }
        return message
    }

    BuildGui() {
        g := this.Window := Gui(, "Kweety 0.6.1")
        g.SetFont("s10", "Segoe UI")
        g.MarginX := 20
        g.MarginY := 16
        g.AddText("xm w730", "Пишите меньше. Говорите больше.")
        this.Enabled := g.AddCheckbox("xm y+14", "Замена сокращений включена")
        this.FastPaste := g.AddCheckbox("x+26 yp", "Вставлять весь текст целиком (Ctrl+V)")
        this.Autostart := g.AddCheckbox("xm y+12", "Запускать при входе в Windows, свернув в трей")
        g.AddText("xm y+18", "Заменять после нажатия:")
        this.Keys := Map()
        for i, entry in [["Space", "Пробел"], ["Enter", "Enter"], ["Tab", "Tab"]] {
            key := entry[1], label := entry[2]
            cb := g.AddCheckbox(i = 1 ? "xm y+10" : "x+24 yp", label)
            this.Keys[key] := cb
        }
        this.Immediate := g.AddCheckbox("xm y+12", "Сразу после последнего символа сокращения")
        this.Options := Map("Enabled", this.Enabled, "FastPaste", this.FastPaste, "Immediate", this.Immediate)
        for key, cb in this.Keys
            this.Options[key] := cb
        this.ModeHint := g.AddText("xm y+18 w730 c555555", "")
        g.AddText("xm y+14", "Поиск шаблонов:")
        this.Search := g.AddEdit("x+12 yp-3 w550")
        this.Search.OnEvent("Change", (*) => this.FillList())
        this.List := g.AddListView("xm y+12 w730 r8 -Multi", ["Сокращение", "В другой раскладке", "Текст"])
        this.List.ModifyCol(1, 130)
        this.List.ModifyCol(2, 170)
        this.List.ModifyCol(3, 405)
        this.List.OnEvent("DoubleClick", (*) => this.Edit())
        g.AddButton("xm y+12 w150 Default", "Добавить").OnEvent("Click", (*) => this.Edit(true))
        g.AddButton("x+10 w150", "Изменить").OnEvent("Click", (*) => this.Edit())
        g.AddButton("x+10 w120", "Удалить").OnEvent("Click", (*) => this.Delete())
        g.AddText("xm y+14 w730 c555555", "Двойной щелчок — изменить. Просмотр оформления доступен в редакторе шаблона.")
        this.Status := g.AddText("xm y+12 w730", "")
        g.AddButton("xm y+14 w120", "Горячие клавиши").OnEvent("Click", (*) => this.Settings())
        g.AddButton("x+10 w120", "Исключения").OnEvent("Click", (*) => this.Exclusions())
        g.AddButton("xm y+10 w150", "Папка настроек").OnEvent("Click", (*) => this.OpenData())
        g.AddButton("x+10 w140", "Импорт Punto").OnEvent("Click", (*) => this.ImportPunto())
        this.List.GetPos(&listLeft, , &listWidth)
        this.ApplyButton := g.AddButton("x" (listLeft + listWidth - 120 - 10 - 140) " yp w120", "Применить")
        close := g.AddButton("x+10 w140", "Свернуть в трей")
        this.ApplyButton.OnEvent("Click", (*) => this.SaveOptions())
        close.OnEvent("Click", (*) => this.CloseOptions())
        g.OnEvent("Close", (*) => this.CloseOptions())
        g.OnEvent("Escape", (*) => this.CloseOptions())
        for property, control in this.Options
            control.OnEvent("Click", (*) => this.UpdateOptionControls())
        this.Autostart.OnEvent("Click", (*) => this.UpdateOptionControls())
        KweetyLayout.Enable(g, this.List, this.ApplyButton, close)
    }

    Show() => this.Window.Show()

    SmokeTest() {
        previousX := -1, rowY := -1
        for key in ["Space", "Enter", "Tab"] {
            this.Keys[key].GetPos(&x, &y)
            if (rowY != -1 && y != rowY) || x <= previousX
                throw Error("Клавиши замены должны быть в одной строке: Пробел, Enter, Tab.")
            previousX := x, rowY := y
        }
        original := this.Config
        testConfig := this.CopyConfig()
        testConfig.LayoutKey := "^+f"
        testConfig.CaseKey := "^!F8"
        testConfig.InvertCaseKey := "^!F10"
        testConfig.MenuKey := "#+F9"
        testConfig.AltShiftSwitch := 1
        testConfig.HistoryBindings := [{Index: 2, Key: "^!2"}, {Index: 3, Key: "^!3"},
            {Index: 4, Key: "^!4"}, {Index: 5, Key: "^!5"}]
        testConfig.AlternateCopyKey := "!c"
        testConfig.AlternateHistoryBindings := [{Index: 1, Key: "!v"}, {Index: 2, Key: "!+v"}]
        testConfig.Items := []
        Loop Parse "йцукенгшщзхъфывапролджэячсмитьбюё"
            testConfig.Items.Push({Trigger: A_LoopField, Text: "Тест`n{Enter}"})
        testConfig.Items.Push({Trigger: "hello", Text: "Z sort test"}, {Trigger: "café", Text: "A sort test"})
        testConfig.Items.Push({Trigger: "", Text: "C sort test"}, {Trigger: "", Text: "B sort test"})
        this.Config := testConfig
        this.Apply()
        if this.FeatureKeys.Length != 8 || this.AlternateKeys.Length != 3
            throw Error("Both histories must register every configured binding")
        this.Search.Value := "sort test"
        this.FillList()
        this.List.ModifyCol(3, "Sort")
        if this.List.GetText(1, 1) != "café" || this.ItemIndexAt(1) != testConfig.Items.Length - 2
            throw Error("The sorted row did not identify the letter-only abbreviation")
        this.List.Modify(2, "Select Focus")
        editor := this.Edit()
        if this.List.GetText(2, 1) != "" || this.RichEditor.Export().Text != "B sort test"
            throw Error("The selected sorted row opened the wrong picker-only template")
        editor.Destroy()
        this.RichEditor := false
        this.Window.Opt("-Disabled")
        this.Search.Value := ""
        pickerTest := Gui()
        pickerList := pickerTest.AddListView(, ["Сокращение", "Текст"])
        pickerItems := Map()
        this.FillPicker(pickerList, "CAFÉ", pickerItems)
        if pickerList.GetCount() != 1 || pickerList.GetText(1, 1) != "café"
            throw Error("The picker did not find the letter-only abbreviation")
        this.FillPicker(pickerList, "sort test", pickerItems)
        pickerList.ModifyCol(2, "Sort")
        if pickerItems[KweetyApp.ListItemId(pickerList, 2)].Text != "B sort test"
            || pickerItems[KweetyApp.ListItemId(pickerList, 3)].Text != "C sort test"
            throw Error("The sorted picker did not identify both picker-only templates")
        pickerTest.Destroy()
        this.Config.Items := []
        this.Apply()
        this.Config := original
        this.Apply()
        editor := this.Edit(true)
        fieldMenu := this.BuildClipboardFieldMenu(this.RichEditor)
        if DllCall("GetMenuItemCount", "Ptr", fieldMenu.Handle, "Int") != 3
            throw Error("The clipboard field menu must offer three sources")
        for index in [1, 2] {
            submenu := DllCall("GetSubMenu", "Ptr", fieldMenu.Handle, "Int", index, "Ptr")
            if DllCall("GetMenuItemCount", "Ptr", submenu, "Int") != 20
                throw Error("The clipboard field menu must offer all history positions")
        }
        this.InsertClipboardField(this.RichEditor, "{{clipboard:2}}")
        if this.RichEditor.Export().Text != "{{clipboard:2}}" || !editor.ClipboardFields.Value
            throw Error("The template editor did not insert and enable the clipboard field")
        if !editor.ClipboardFallbackMode.Enabled || editor.ClipboardFallbackMode.Value != 1
            || editor.ClipboardFallbackText.Enabled || this.ReadClipboardField("alternate", 3) != ""
            throw Error("Missing clipboard fields must default to skipping")
        editor.ClipboardFallbackMode.Choose(3)
        this.UpdateClipboardFallbackControls(editor)
        if !editor.ClipboardFallbackText.Enabled
            throw Error("The custom fallback text must be editable")
        editor.Destroy()
        this.RichEditor := false
        this.Window.Opt("-Disabled")
        this.Config := this.CopyConfig()
        this.Config.Immediate := 1
        this.Config.Space := 0, this.Config.Enter := 0, this.Config.Tab := 0
        this.Apply()
        if !this.Immediate.Enabled
            throw Error("Immediate control unavailable")
        this.ResetOptions()
        for key, control in this.Keys
            if control.Enabled
                throw Error("Terminator controls must be disabled in immediate mode")
        this.Config := original
        this.Apply()
        this.ResetOptions()
        this.Refresh()
        exceptions := this.Exclusions()
        exceptions.Destroy()
        this.Window.Opt("-Disabled")
        settings := this.Settings()
        originalCount := this.Config.AlternateHistoryBindings.Length
        Loop 20
            settings.SetBinding(settings.Alternate, 0, {Index: A_Index, Key: ""})
        settings.Dialog.Show("Hide w620 h340")
        settings.Dialog.GetClientPos(, , &settingsWidth, &settingsHeight)
        settings.Resize(settings.Dialog, 0, settingsWidth, settingsHeight)
        list := settings.Alternate.List
        list.GetPos(, &listY, , &listHeight)
        settings.SaveButton.GetPos(, &saveY, , &saveHeight)
        if listY + listHeight >= saveY || saveY + saveHeight >= settingsHeight
            throw Error("The resized Hotkeys window must keep its footer visible")
        ; LVM_GETCOUNTPERPAGE reports the visible capacity of the resized list.
        if list.GetCount() != originalCount + 20 || SendMessage(0x1028, 0, 0, list.Hwnd) >= list.GetCount()
            throw Error("The resized history list must scroll when its rows exceed the visible space")
        SendMessage(0x1013, list.GetCount() - 1, 0, list.Hwnd) ; LVM_ENSUREVISIBLE
        if !SendMessage(0x1027, 0, 0, list.Hwnd) ; LVM_GETTOPINDEX
            throw Error("The history list must scroll to its last row")
        settings.RemoveBinding(settings.Alternate)
        if list.GetCount() != originalCount + 19 || this.Config.AlternateHistoryBindings.Length != originalCount
            throw Error("Removing a row must affect only the settings draft")
        settings.Dialog.Destroy()
        this.Window.Opt("-Disabled")
        picker := this.Picker()
        picker.Destroy()
        enabled := this.Config.Enabled
        this.Config.Enabled := !enabled
        this.UpdateTray()
        this.Config.Enabled := enabled
        this.UpdateTray()
    }

    Refresh() {
        this.FillList()
        this.Status.Text := (this.Config.Enabled ? "● Работает" : "● Приостановлено") "  ·  Шаблонов: " this.Config.Items.Length
        this.UpdateTray()
    }

    UpdateTray() {
        A_IconTip := "Kweety — замена " (this.Config.Enabled ? "включена" : "выключена")
        if !this.HasOwnProp("TrayLabel")
            return
        label := this.Config.Enabled ? "Замена включена — выключить" : "Замена выключена — включить"
        if label != this.TrayLabel {
            A_TrayMenu.Rename(this.TrayLabel, label)
            this.TrayLabel := label
        }
        if this.Config.Enabled
            A_TrayMenu.Check(label)
        else
            A_TrayMenu.Uncheck(label)
    }

    FillList() {
        this.List.Delete(), this.VisibleItemIndices.Clear()
        for index, item in this.Config.Items {
            if !KweetyText.Matches(item, this.Search.Value)
                continue
            aliases := KweetyCore.Aliases(item.Trigger)
            preview := StrReplace(StrReplace(item.Text, "`r"), "`n", " ↵ ")
            row := this.List.Add(, item.Trigger, aliases[aliases.Length], SubStr(preview, 1, 180))
            this.VisibleItemIndices[KweetyApp.ListItemId(this.List, row)] := index
        }
    }

    ItemIndexAt(row) => row ? this.VisibleItemIndices.Get(KweetyApp.ListItemId(this.List, row), 0) : 0

    ; Windows assigns IDs that stay with the rows when the list is sorted.
    static ListItemId(list, row) => SendMessage(0x10B4, row - 1, 0, list.Hwnd) ; LVM_MAPINDEXTOID

    Apply() {
        this.CachedWindow := 0
        HotIf(this.Condition)
        for key in this.FeatureKeys
            Hotkey(key, "Off")
        this.FeatureKeys := []
        HotIf(this.AlternateCondition)
        for key in this.AlternateKeys
            Hotkey(key, "Off")
        this.AlternateKeys := []
        HotIf(this.Condition)
        for name in this.Registered
            Hotstring(name, , "Off")
        this.Registered := []
        endings := (this.Config.Space ? " " : "") (this.Config.Enter ? "`n" : "") (this.Config.Tab ? "`t" : "")
        Hotstring("EndChars", endings)
        for item in this.Config.Items {
            if item.Trigger = ""
                continue
            payload := this.CompileExpansion(item)
            for alias in KweetyCore.Aliases(item.Trigger) {
                ; B0: delete the abbreviation in the SAME send as its replacement.
                name := ":" (this.Config.Immediate ? "*" : "") "B0OC1X:" alias
                Hotstring(name, this.Expand.Bind(this, payload, StrLen(alias), item), "On")
                this.Registered.Push(name)
            }
        }
        used := Map()
        try {
            for kind, property in Map("layout", "LayoutKey", "case", "CaseKey", "invert", "InvertCaseKey", "menu", "MenuKey") {
                action := kind = "menu" ? this.Picker.Bind(this) : this.Transform.Bind(this, kind)
                this.RegisterFeatureKey(this.Config.%property%, action, used, this.FeatureKeys)
            }
            for binding in this.Config.HistoryBindings
                this.RegisterFeatureKey(binding.Key, this.PasteHistory.Bind(this, this.History, binding.Index), used, this.FeatureKeys)
            HotIf(this.AlternateCondition)
            this.RegisterFeatureKey(this.Config.AlternateCopyKey, this.CopyAlternate.Bind(this), used, this.AlternateKeys)
            for binding in this.Config.AlternateHistoryBindings
                this.RegisterFeatureKey(binding.Key, this.PasteHistory.Bind(this, this.AlternateHistory, binding.Index), used, this.AlternateKeys)
        } finally HotIf()
        Hotstring("Reset")
        this.InputLanguage.SetEnabled(this.Config.AltShiftSwitch)
    }

    RegisterFeatureKey(key, action, used, registered) {
        key := KweetyShortcut.Normalize(key)
        if key = ""
            return
        binding := KweetyShortcut.Binding(key)
        if used.Has(binding)
            throw Error("Горячие клавиши не должны совпадать.")
        used[binding] := true
        Hotkey(binding, action, "On")
        registered.Push(binding)
    }

    CompileExpansion(item) {
        fields := KweetyCore.ClipboardFields(item)
        paste := KweetyPaste.UsesClipboard(this.Config.FastPaste, item)
        return {Fields: fields, Paste: paste, Batches: paste || fields.Length ? [] : KweetyCore.CompileBatches(item.Text)}
    }

    ReadClipboardField(source, index) {
        if source = "current"
            return this.Paste.ReadText()
        history := source = "alternate" ? this.AlternateHistory : this.History
        entry := history.Get(index, false)
        return entry ? KweetyWindowsClipboard.SnapshotText(entry) : ""
    }

    Expand(payload, eraseCount, item, *) {
        ; Prevent a second expansion from interrupting a long template.
        if this.HasOwnProp("Expanding") && this.Expanding
            return
        this.Expanding := true
        try {
            target := WinExist("A")
            if !this.WaitForInput(target)
                return
            text := item.Text
            if payload.Fields.Length {
                Critical("On")
                try resolved := KweetyCore.ResolveClipboardFields(item, payload.Fields, this.ReadClipboardField.Bind(this))
                finally Critical("Off")
                text := resolved.Text
            }
            if !WinActive("ahk_id " target)
                return
            if text = "" {
                if eraseCount
                    SendInput("{Backspace " eraseCount "}")
                return
            }
            if payload.Paste {
                rich := item.HasOwnProp("Formatting") && item.Formatting && item.HasOwnProp("Rtf") && item.Rtf != ""
                rtf := rich ? item.Rtf : "", html := rich && item.HasOwnProp("Html") ? item.Html : ""
                if payload.Fields.Length && rich {
                    rendered := KweetyRich.SubstituteClipboardFields(item, payload.Fields, resolved)
                    rtf := rendered.Rtf, html := rendered.Html
                }
                ; Keep staging and the synthetic paste adjacent, even if Ctrl+V arrives.
                Critical("On")
                try {
                    if !WinActive("ahk_id " target)
                        return
                    if !this.Paste.Prepare(text, rtf, html) {
                        TrayTip("Не удалось получить буфер обмена. Сокращение осталось на месте; повторите его набор.", "Kweety — вставка не выполнена", 2)
                        return
                    }
                    try {
                        if WinActive("ahk_id " target)
                            SendInput(eraseCount ? KweetyPaste.PasteKeys(eraseCount) : "^v")
                    } finally this.Paste.ScheduleRestore()
                } finally Critical("Off")
            } else {
                ; Pace ordinary keys and yield between Unicode batches.
                batches := payload.Fields.Length ? KweetyCore.CompileBatches(text) : payload.Batches
                if !WinActive("ahk_id " target)
                    return
                SetKeyDelay(0, 10)
                if eraseCount {
                    SendEvent("{Backspace " eraseCount "}")
                    Sleep(40)
                }
                for batch in batches {
                    if !WinActive("ahk_id " target)
                        break
                    SendEvent(batch)
                    Sleep(10)
                }
            }
        } catch as err {
            TrayTip(err.Message, "Kweety — вставка не выполнена", 2)
        } finally {
            Hotstring("Reset")
            this.Expanding := false
        }
    }

    WaitForInput(target) {
        ; Do not paste with a still-held Shift/Alt/trigger key from the shortcut.
        for key in ["Ctrl", "Alt", "Shift", "LWin", "RWin", "Space", "Enter", "Tab"]
            if !KeyWait(key, "T1")
                return false
        return target && WinActive("ahk_id " target)
    }

    Persist(cfg, autostart := unset) {
        previous := this.Config
        startupChanged := false
        try {
            this.Config := cfg
            this.Apply()
            if IsSet(autostart) && autostart != this.Startup.IsEnabled() {
                this.Startup.SetEnabled(autostart)
                startupChanged := true
            }
            KweetyStore.Save(this.Path, cfg)
        }
        catch as err {
            this.Config := previous
            this.Apply()
            message := err.Message
            if startupChanged {
                try this.Startup.SetEnabled(!autostart)
                catch as rollbackError
                    message .= "`n`nНе удалось восстановить автозапуск.`n" rollbackError.Message
            }
            MsgBox(message, "Не удалось сохранить", "Iconx")
            return false
        }
        this.Refresh()
        return true
    }

    CopyConfig() => {Immediate: this.Config.Immediate,
        AlternateCopyKey: this.Config.AlternateCopyKey,
        HistoryBindings: this.Config.HistoryBindings.Clone(), AlternateHistoryBindings: this.Config.AlternateHistoryBindings.Clone(),
        Enabled: this.Config.Enabled, FastPaste: this.Config.FastPaste, Space: this.Config.Space,
        Enter: this.Config.Enter, Tab: this.Config.Tab, Items: this.Config.Items.Clone(),
        LayoutKey: this.Config.LayoutKey, CaseKey: this.Config.CaseKey, InvertCaseKey: this.Config.InvertCaseKey, MenuKey: this.Config.MenuKey,
        AltShiftSwitch: this.Config.AltShiftSwitch, Excluded: this.Config.Excluded.Clone()}

    OptionsChanged() {
        for property, control in this.Options
            if control.Value != this.Config.%property%
                return true
        return this.Autostart.Value != this.Startup.IsEnabled()
    }

    ResetOptions() {
        for property, control in this.Options
            control.Value := this.Config.%property%
        this.Autostart.Value := this.Startup.IsEnabled()
        this.UpdateOptionControls()
    }

    UpdateOptionControls() {
        for key, control in this.Keys
            control.Enabled := !this.Immediate.Value
        this.ModeHint.Text := this.FastPaste.Value
            ? "Ctrl+V: быстрая вставка через буфер, с оформлением, если оно включено у шаблона."
            : "Режим набора: переносы — Shift+Enter. По умолчанию оформление вставляется через Ctrl+V."
        this.ApplyButton.Enabled := this.OptionsChanged()
    }

    SaveOptions() {
        if !this.OptionsChanged()
            return true
        this.Window.Opt("+OwnDialogs")
        cfg := this.CopyConfig()
        for property, control in this.Options
            cfg.%property% := control.Value
        if !this.Persist(cfg, this.Autostart.Value) {
            this.UpdateOptionControls()
            return false
        }
        this.ResetOptions()
        return true
    }

    CloseOptions(exit := false, restart := false) {
        if this.HasOwnProp("Expanding") && this.Expanding {
            TrayTip("Дождитесь завершения вставки.", "Kweety", 1)
            return false
        }
        if this.OptionsChanged() {
            answer := MsgBox("Применить изменения перед закрытием?`n`n«Нет» — закрыть без сохранения.",
                "Несохранённые изменения", "YesNoCancel Default3 Icon? Owner" this.Window.Hwnd)
            if answer = "Cancel" || (answer = "Yes" && !this.SaveOptions())
                return true
            this.ResetOptions()
        }
        if restart {
            if !this.Paste.Restore() {
                TrayTip("Буфер обмена занят. Повторите перезапуск.", "Kweety", 2)
                return false
            }
            try Reload()
            catch as err {
                MsgBox(err.Message, "Не удалось перезапустить Kweety", "Iconx")
                return false
            }
        }
        if exit
            ExitApp()
        this.Window.Hide()
        return true
    }

    Toggle() {
        cfg := this.CopyConfig()
        followTray := this.Enabled.Value = cfg.Enabled
        cfg.Enabled := !cfg.Enabled
        if this.Persist(cfg) {
            if followTray
                this.Enabled.Value := cfg.Enabled
            this.UpdateOptionControls()
        }
    }

    OpenData() {
        DirCreate(A_AppData "\Kweety")
        Run('explorer.exe "' A_AppData '\Kweety"')
    }

    Delete() {
        selectedRow := this.List.GetNext()
        row := this.ItemIndexAt(selectedRow)
        if !row
            return
        trigger := this.Config.Items[row].Trigger
        name := trigger != "" ? trigger : this.List.GetText(selectedRow, 3)
        if MsgBox("Удалить «" name "»?", "Удаление шаблона", "YesNo Icon?") != "Yes"
            return
        cfg := this.CopyConfig()
        cfg.Items.RemoveAt(row)
        this.Persist(cfg)
    }

    Edit(isNew := false) {
        row := isNew ? 0 : this.ItemIndexAt(this.List.GetNext())
        if !isNew && !row
            return
        original := row ? this.Config.Items[row] : {Trigger: "", Text: ""}
        editor := Gui("+Owner" this.Window.Hwnd, row ? "Изменить шаблон" : "Новый шаблон")
        editor.SetFont("s10", "Segoe UI")
        editor.MarginX := 20
        editor.MarginY := 16
        editor.AddText(, "Сокращение (необязательно)")
        trigger := editor.AddEdit("xm y+6 w580", original.Trigger)
        editor.AddText("xm y+8 w580 c555555", "Без сокращения шаблон доступен в «Меню шаблонов».`nДопустимы буквы, цифры, _ и -. Вторая раскладка добавляется автоматически.")
        editor.AddText("xm y+12", "Способ вставки")
        editor.InsertMode := editor.AddDropDownList("xm y+6 w320 Choose" KweetyPaste.InsertMode(original),
            ["По общим настройкам", "Через буфер обмена (Ctrl+V)", "Набором клавиш"])
        formatting := editor.AddCheckbox("xm y+12", "Использовать оформление")
        formatting.Value := original.HasOwnProp("Formatting") && original.Formatting
        editor.Formatting := formatting
        editor.OriginalFormatting := formatting.Value
        editor.ClipboardFields := editor.AddCheckbox("x+26 yp", "Подставлять текст из буфера")
        editor.ClipboardFields.Value := KweetyCore.UsesClipboardFields(original)
        editor.AddText("xm y+15 w175 h20", "Если в поле нет текста")
        editor.ClipboardFallbackMode := editor.AddDropDownList("x+8 yp-3 w178 Choose" KweetyCore.ClipboardFallbackMode(original),
            ["Пропустить поле", "Вставить обозначение", "Использовать свой текст"])
        editor.ClipboardFallbackText := editor.AddEdit("x+8 yp w211 Limit50000", KweetyCore.ClipboardFallbackText(original))
        SendMessage(0x1501, 0, StrPtr("Запасной текст"), editor.ClipboardFallbackText.Hwnd) ; EM_SETCUEBANNER
        refreshFallback := (*) => this.UpdateClipboardFallbackControls(editor)
        editor.ClipboardFields.OnEvent("Click", refreshFallback)
        editor.ClipboardFallbackMode.OnEvent("Change", refreshFallback)
        refreshFallback.Call()

        bodyHeading := editor.AddText("xm y+23 w235 h20", "Текст подстановки")
        bodyHeading.SetFont("Bold")
        pasteButton := editor.AddButton("x318 yp-5 w112 h30", "Вставить")
        pasteButton.OnEvent("Click", (*) => this.PasteSystem(body))
        fieldButton := editor.AddButton("x+8 yp w162 h30", "Поле из буфера ▾")
        fieldButton.OnEvent("Click", (button, *) => this.ShowClipboardFieldMenu(button, body))
        editor.AddButton("xm y+8 w80 h30", "Жирный").OnEvent("Click", (*) => this.EditorFormat(body, "bold"))
        editor.AddButton("x+6 yp w75 h30", "Курсив").OnEvent("Click", (*) => this.EditorFormat(body, "italic"))
        editor.AddButton("x+6 yp w128 h30", "Подчёркивание").OnEvent("Click", (*) => this.EditorFormat(body, "underline"))
        editor.ColorButton := editor.AddButton("x+6 yp w60 h30", "Цвет")
        editor.ColorButton.OnEvent("Click", (*) => this.SetColor(body))
        editor.ColorSwatch := editor.AddProgress("x+4 yp+6 w19 h18 -Theme Border c000000", 100)
        editor.AddButton("x+12 yp-6 w82 h30", "Ссылка").OnEvent("Click", (*) => this.AddLink(editor, body))
        body := KweetyRichEdit(editor, "xm y+8 w580 h240", original)
        this.RichEditor := body
        body.WatchSelection(() => this.UpdateEditorColor(body))
        this.UpdateEditorColor(body)
        editor.AddText("xm y+10 w580 c555555", "Ctrl+V передаёт оформление. Набор клавиш вставляет обычный текст.")
        close := (*) => this.CloseEditor(editor, trigger, body, original)
        editor.AddButton("xm y+16 w140", "Сохранить").OnEvent("Click", (*) => this.SaveEditor(editor, trigger, body, row))
        editor.AddButton("x+10 w140", "Отмена").OnEvent("Click", close)
        editor.OnEvent("Close", close)
        editor.OnEvent("Escape", close)
        this.Window.Opt("+Disabled")
        KweetyLayout.Enable(editor, body.Control, pasteButton, fieldButton)
        editor.Show(this.Testing ? "Hide" : "")
        if !this.Testing
            trigger.Focus()
        return editor
    }

    CloseEditor(editor, trigger, body, original) {
        if (trigger.Value != original.Trigger || body.Dirty() || editor.Formatting.Value != editor.OriginalFormatting
            || editor.ClipboardFields.Value != KweetyCore.UsesClipboardFields(original)
            || editor.ClipboardFallbackMode.Value != KweetyCore.ClipboardFallbackMode(original)
            || !(editor.ClipboardFallbackText.Value == KweetyCore.ClipboardFallbackText(original))
            || editor.InsertMode.Value != KweetyPaste.InsertMode(original))
            && MsgBox("Закрыть без сохранения изменений?", "Kweety", "YesNo Icon?") != "Yes"
            return true
        return this.FinishEditor(editor)
    }

    FinishEditor(editor) {
        this.Window.Opt("-Disabled")
        this.RichEditor := false
        editor.Destroy()
        this.Show()
        return true
    }

    SaveEditor(editor, trigger, body, row) {
        cfg := this.CopyConfig()
        item := body.Export()
        item.Formatting := editor.Formatting.Value
        item.ClipboardFields := editor.ClipboardFields.Value
        item.ClipboardFallbackMode := editor.ClipboardFallbackMode.Value
        item.ClipboardFallbackText := editor.ClipboardFallbackText.Value
        item.InsertMode := editor.InsertMode.Value
        item.Trigger := StrLower(Trim(trigger.Value))
        if row
            cfg.Items[row] := item
        else
            cfg.Items.Push(item)
        if this.Persist(cfg)
            this.FinishEditor(editor)
    }

    EditorFormat(body, kind, value := "") {
        body.Format(kind, value)
        body.Control.Gui.Formatting.Value := true
        this.UpdateEditorColor(body)
    }

    BuildClipboardFieldMenu(body) {
        choices := Menu()
        insert := this.InsertClipboardField.Bind(this, body)
        choices.Add("Текущий буфер Windows", insert.Bind("{{clipboard}}"))
        for source in ["clipboard", "alternate"] {
            history := Menu()
            Loop 20
                history.Add("Запись №" A_Index, insert.Bind("{{" source ":" A_Index "}}"))
            choices.Add(source = "clipboard" ? "Обычная история Ctrl+C" : "Отдельная история Alt+C", history)
        }
        return choices
    }

    ShowClipboardFieldMenu(button, body) {
        choices := this.BuildClipboardFieldMenu(body)
        bounds := Buffer(16)
        DllCall("GetWindowRect", "Ptr", button.Hwnd, "Ptr", bounds)
        CoordMode("Menu", "Screen")
        choices.Show(NumGet(bounds, 0, "Int"), NumGet(bounds, 12, "Int"))
    }

    InsertClipboardField(body, token, *) {
        editor := body.Control.Gui
        editor.ClipboardFields.Value := true
        this.UpdateClipboardFallbackControls(editor)
        body.ReplaceSelection(token)
    }

    UpdateClipboardFallbackControls(editor) {
        enabled := editor.ClipboardFields.Value
        editor.ClipboardFallbackMode.Enabled := enabled
        editor.ClipboardFallbackText.Enabled := enabled && editor.ClipboardFallbackMode.Value = 3
    }

    EditorPaste(body) {
        if body.PasteFormatted()
            body.Control.Gui.Formatting.Value := true
        this.UpdateEditorColor(body)
    }

    PasteSystem(body := false) {
        Critical("On")
        try {
            target := WinExist("A")
            if !this.Paste.Restore() {
                TrayTip("Буфер обмена занят. Повторите вставку.", "Kweety", 2)
                return
            }
            if !target || !WinActive("ahk_id " target)
                return
            if body || this.EditorFocused()
                this.EditorPaste(body ? body : this.RichEditor)
            else
                SendInput("^{vk56}")
        } finally Critical("Off")
    }

    UpdateEditorColor(body) {
        if this.RichEditor != body
            return
        editor := body.Control.Gui
        color := body.CurrentColor()
        editor.ColorSwatch.Opt("c" (color != "" ? color : "808080"))
        editor.ColorSwatch.Value := color != "" ? 100 : 0
    }

    AddLink(editor, body) {
        link := body.LinkContext()
        dialog := Gui("+Owner" editor.Hwnd, "Ссылка")
        dialog.SetFont("s10", "Segoe UI")
        dialog.AddText(, "Текст ссылки")
        label := dialog.AddEdit("xm y+5 w440 r2", link.Label)
        dialog.AddText("xm y+12", "Адрес")
        address := dialog.AddEdit("xm y+5 w440", link.Url)
        cancel := (*) => this.CloseLinkDialog(editor, body, dialog)
        dialog.AddButton("xm y+12 w105 Default", "Сохранить").OnEvent("Click",
            (*) => this.SaveLink(editor, body, dialog, link, address, label))
        dialog.AddButton("x+8 w105", "Отмена").OnEvent("Click", cancel)
        dialog.OnEvent("Close", cancel)
        dialog.OnEvent("Escape", cancel)
        editor.Opt("+Disabled")
        dialog.Show()
        address.Focus()
    }

    CloseLinkDialog(editor, body, dialog) {
        editor.Opt("-Disabled")
        dialog.Destroy()
        body.Focus()
    }

    SaveLink(editor, body, dialog, link, address, label) {
        url := KweetyRich.LinkUrl(address.Value)
        if url = "" {
            dialog.Opt("+OwnDialogs")
            MsgBox("Введите адрес с https://, http://, ftp://, mailto: или tel:.", "Ссылка", "Icon!")
            address.Focus()
            return
        }
        text := label.Value
        if text == link.Label && link.Label == link.Url
            text := url
        this.CloseLinkDialog(editor, body, dialog)
        body.Select(link.Start, link.End)
        body.InsertLink(url, text)
        editor.Formatting.Value := true
        this.UpdateEditorColor(body)
    }

    SetColor(body) {
        color := body.CurrentColor()
        rgb := color = "" ? 0 : Integer("0x" color)
        bgr := ((rgb & 255) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 255)
        if !this.HasOwnProp("CustomColors")
            this.CustomColors := Buffer(64, 0)
        picker := Buffer(A_PtrSize = 8 ? 72 : 36, 0)
        NumPut("UInt", picker.Size, picker)
        NumPut("Ptr", DllCall("GetParent", "Ptr", body.Hwnd, "Ptr"), picker, A_PtrSize)
        NumPut("UInt", bgr, picker, A_PtrSize * 3)
        NumPut("Ptr", this.CustomColors.Ptr, picker, A_PtrSize * 4)
        NumPut("UInt", 3, picker, A_PtrSize * 5)
        if DllCall("comdlg32\ChooseColorW", "Ptr", picker)
            this.EditorFormat(body, "color", body.ColorHex(NumGet(picker, A_PtrSize * 3, "UInt")))
        else
            body.Focus()
    }

    EditorFocused() => IsObject(this.RichEditor) && DllCall("GetFocus", "Ptr") = this.RichEditor.Hwnd

    Allowed(hwnd := 0) {
        if this.Testing || !this.Config.Enabled
            return false
        hwnd := hwnd ? hwnd : WinExist("A")
        if !hwnd
            return false
        try {
            if WinGetPID("ahk_id " hwnd) = DllCall("GetCurrentProcessId")
                return false
        } catch
            return false
        if this.CachedWindow != hwnd {
            this.CachedWindow := hwnd
            try {
                this.CachedName := WinGetProcessName("ahk_id " hwnd)
                this.CachedPath := WinGetProcessPath("ahk_id " hwnd)
            } catch {
                this.CachedWindow := 0
                return false
            }
        }
        return !KweetyText.Excluded(this.Config.Excluded, this.CachedName, this.CachedPath)
    }

    Transform(kind, *) {
        if this.HasOwnProp("Expanding") && this.Expanding
            return
        Critical("On")
        recoverClipboard := false
        try {
            target := WinExist("A")
            if !target
                return
            ; SendInput manages shortcut modifiers itself, including held keys.
            ; Waiting for physical release made held/repeated shortcuts time out.
            if !this.Paste.Restore()
                return
            snapshot := ClipboardAll()
            recoverClipboard := true
            A_Clipboard := ""
            SendInput("^c")
            if !ClipWait(0.15) {
                SendInput("^+{Left}")
                if !WinActive("ahk_id " target) {
                    A_Clipboard := snapshot
                    recoverClipboard := false
                    return
                }
                SendInput("^c")
                if !ClipWait(0.3) {
                    A_Clipboard := snapshot
                    recoverClipboard := false
                    return
                }
            }
            text := A_Clipboard
            this.Paste.SeedOriginal(snapshot)
            recoverClipboard := false
            replacement := kind = "layout" ? KweetyText.Layout(text) : kind = "invert" ? KweetyText.InvertCase(text) : KweetyText.Case(text)
            if this.Paste.Prepare(replacement) {
                try {
                    if WinActive("ahk_id " target)
                        SendInput("^v")
                }
                finally this.Paste.ScheduleRestore()
            } else
                this.Paste.Restore()
        } catch as err {
            if recoverClipboard {
                this.Paste.SeedOriginal(snapshot)
                this.Paste.Restore()
            }
            TrayTip(err.Message, "Kweety — преобразование не выполнено", 2)
        }
        finally {
            KweetyWindowsClipboard.MarkInternal()
            Hotstring("Reset")
            Critical("Off")
        }
    }

    Settings() => KweetyHotkeySettings(this)

    Exclusions() {
        dialog := Gui("+Owner" this.Window.Hwnd, "Программы-исключения")
        dialog.SetFont("s10", "Segoe UI")
        dialog.AddText("w540", "Имя EXE или полный путь, по одному в строке.`nВ этих программах отключены сокращения и горячие клавиши.")
        rules := ""
        for rule in this.Config.Excluded
            rules .= rule "`r`n"
        excluded := dialog.AddEdit("xm y+8 w540 r8", rules)
        dialog.AddButton("xm y+8 w200", "Добавить программу…").OnEvent("Click", (*) => this.AddExclusion(excluded))
        close := (*) => (this.Window.Opt("-Disabled"), dialog.Destroy(), this.Show())
        dialog.AddButton("xm y+12 w140", "Сохранить").OnEvent("Click", (*) => this.SaveExclusions(excluded, close))
        dialog.AddButton("x+10 w140", "Отмена").OnEvent("Click", close)
        dialog.OnEvent("Close", close)
        dialog.OnEvent("Escape", close)
        this.Window.Opt("+Disabled")
        KweetyLayout.Enable(dialog, excluded)
        dialog.Show(this.Testing ? "Hide" : "")
        return dialog
    }

    SaveExclusions(excluded, close) {
        cfg := this.CopyConfig()
        cfg.Excluded := []
        for rule in StrSplit(excluded.Value, "`n", "`r")
            if Trim(rule) != ""
                cfg.Excluded.Push(Trim(rule))
        if this.Persist(cfg)
            close.Call()
    }

    CopyAlternate(*) {
        if this.HasOwnProp("Expanding") && this.Expanding
            return
        Critical("On")
        try {
            target := WinExist("A")
            if this.EditorFocused()
                copy := this.RichEditor.Copy.Bind(this.RichEditor)
            else
                copy := () => WinActive("ahk_id " target) && SendInput("^{vk43}")
            if target && (entry := this.Paste.CopySnapshot(copy))
                this.AlternateHistory.Remember(entry)
        } catch as err {
            TrayTip(err.Message, "Отдельная история буфера Kweety", 2)
        } finally {
            Hotstring("Reset")
            Critical("Off")
        }
    }

    PasteHistory(history, index, *) {
        if this.HasOwnProp("Expanding") && this.Expanding
            return
        Critical("On")
        prepared := false, sentExternally := false
        try {
            target := WinExist("A")
            body := this.EditorFocused() ? this.RichEditor : false
            if !target || !(prepared := this.Paste.PrepareSnapshot(history.Get(index)))
                return
            if WinActive("ahk_id " target) {
                if body && this.EditorFocused()
                    this.EditorPaste(body)
                else if !body {
                    SendInput("^{vk56}")
                    sentExternally := true
                }
            }
        } catch as err {
            TrayTip(err.Message, "История буфера Kweety", 2)
        } finally {
            if prepared {
                if sentExternally
                    this.Paste.ScheduleRestore()
                else
                    this.Paste.Restore()
            }
            Hotstring("Reset")
            Critical("Off")
        }
    }

    AddExclusion(control) {
        path := FileSelect(1, , "Выберите программу-исключение", "Программы (*.exe)")
        if path != "" {
            SplitPath(path, &name)
            control.Value := RTrim(control.Value, "`r`n") (control.Value = "" ? "" : "`r`n") name
        }
    }

    Picker(*) {
        target := WinExist("A")
        if !this.Testing && !this.Allowed(target)
            return
        popup := Gui("+AlwaysOnTop +ToolWindow", "Вставить шаблон — Kweety")
        popup.SetFont("s10", "Segoe UI")
        search := popup.AddEdit("w620")
        list := popup.AddListView("xm y+10 w620 r10 -Multi", ["Сокращение", "Текст"])
        list.ModifyCol(1, 120), list.ModifyCol(2, 470)
        itemsById := Map()
        fill := (*) => this.FillPicker(list, search.Value, itemsById)
        search.OnEvent("Change", fill)
        insert := (*) => this.PickInsert(popup, list, itemsById, target)
        popup.AddButton("xm y+10 w140 Default", "Вставить").OnEvent("Click", insert)
        popup.AddButton("x+10 w140", "Отмена").OnEvent("Click", (*) => popup.Destroy())
        list.OnEvent("DoubleClick", insert)
        popup.OnEvent("Escape", (*) => popup.Destroy())
        popup.OnEvent("Close", (*) => popup.Destroy())
        fill.Call()
        KweetyLayout.Enable(popup, list)
        popup.Show(this.Testing ? "Hide" : "")
        if !this.Testing
            search.Focus()
        return popup
    }

    FillPicker(list, query, itemsById) {
        list.Delete(), itemsById.Clear()
        for item in this.Config.Items {
            if KweetyText.Matches(item, query) {
                row := list.Add(, item.Trigger, SubStr(StrReplace(StrReplace(item.Text, "`r"), "`n", " ↵ "), 1, 100))
                itemsById[KweetyApp.ListItemId(list, row)] := item
            }
        }
        if itemsById.Count
            list.Modify(1, "Select Focus")
    }

    PickInsert(popup, list, itemsById, target) {
        row := list.GetNext()
        if !row || !WinExist("ahk_id " target) || !this.Allowed(target)
            return
        item := itemsById[KweetyApp.ListItemId(list, row)]
        popup.Destroy()
        WinActivate("ahk_id " target)
        if WinWaitActive("ahk_id " target, , 0.5)
            this.Expand(this.CompileExpansion(item), 0, item)
    }

    ImportPunto() {
        path := FileSelect(1, KweetyPunto.Find(), "Выберите replace.dat Punto Switcher", "Автозамены Punto (replace.dat)")
        if path = ""
            return
        try result := KweetyPunto.Merge(this.Config.Items, KweetyPunto.Read(path))
        catch as err {
            MsgBox(err.Message, "Импорт Punto", "Iconx")
            return
        }
        SplitPath(path, , &directory)
        try preferences := KweetyPunto.Preferences(directory "\preferences.xml")
        catch as err
            preferences := {Keys: Map(), Excluded: [], Startup: -1, Summary: "Настройки не прочитаны: " err.Message}
        dialog := Gui("+Owner" this.Window.Hwnd, "Предпросмотр импорта Punto")
        dialog.SetFont("s10", "Segoe UI")
        dialog.AddText("w720", "Будет добавлено: " result.Added ". Пропущено: " result.Skipped.Length ".`n"
            . (result.RemovedStarter ? "Стандартный тестовый шаблон будет удалён. " : "")
            . "Ваши шаблоны и файлы Punto не изменяются.")
        preview := dialog.AddListView("xm y+12 w720 r7", ["Сокращение", "Текст"])
        preview.ModifyCol(1, 140), preview.ModifyCol(2, 550)
        Loop result.Added {
            item := result.Items[result.Items.Length - result.Added + A_Index]
            preview.Add(, item.Trigger, SubStr(StrReplace(StrReplace(item.Text, "`r"), "`n", " ↵ "), 1, 180))
        }
        issues := ""
        for issue in result.Skipped
            issues .= issue "`r`n"
        dialog.AddEdit("xm y+10 w720 r3 ReadOnly", issues = "" ? "Конфликтов нет." : issues)
        dialog.AddEdit("xm y+10 w720 r4 ReadOnly", preferences.Summary)
        options := dialog.AddCheckbox("xm y+10", "Перенести найденные клавиши замены и программы-исключения")
        options.Enabled := preferences.Keys.Count || preferences.Excluded.Length
        autostart := dialog.AddCheckbox("xm y+10", "Перенести настройку автозапуска (Kweety запускается в трей)")
        autostart.Enabled := preferences.Startup != -1
        close := (*) => (this.Window.Opt("-Disabled"), dialog.Destroy(), this.Show())
        dialog.AddButton("xm y+12 w160", "Импортировать").OnEvent("Click", (*) => this.SaveImport(result, preferences, options.Value, autostart.Value, close))
        dialog.AddButton("x+10 w140", "Отмена").OnEvent("Click", close)
        dialog.OnEvent("Close", close), dialog.OnEvent("Escape", close)
        this.Window.Opt("+Disabled")
        KweetyLayout.Enable(dialog, preview)
        dialog.Show()
    }

    SaveImport(result, preferences, copyOptions, copyStartup, close) {
        cfg := this.CopyConfig(), cfg.Items := result.Items
        if copyOptions {
            for key, value in preferences.Keys
                cfg.%key% := value
            for rule in preferences.Excluded
                if !KweetyText.Excluded(cfg.Excluded, rule)
                    cfg.Excluded.Push(rule)
        }
        oldStartup := this.Startup.IsEnabled()
        followStartup := this.Autostart.Value = oldStartup
        if copyStartup {
            try this.Startup.SetEnabled(preferences.Startup)
            catch as err {
                MsgBox(err.Message, "Не удалось перенести автозапуск", "Iconx")
                return
            }
        }
        if this.Persist(cfg) {
            if followStartup
                this.Autostart.Value := this.Startup.IsEnabled()
            this.UpdateOptionControls()
            close.Call()
        } else if copyStartup
            this.Startup.SetEnabled(oldStartup)
    }
}
