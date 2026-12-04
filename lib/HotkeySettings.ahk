#Requires AutoHotkey v2.0

class KweetyHotkeySettings {
    __New(app) {
        this.App := app
        this.Config := app.CopyConfig()
        dialog := this.Dialog := Gui("+Owner" app.Window.Hwnd " +Resize +MinSize620x340", "Горячие клавиши")
        dialog.SetFont("s10", "Segoe UI")
        this.Tabs := dialog.AddTab2("x12 y12 w636 h330", ["Общие", "История буфера", "Отдельная история"])
        this.Tabs.UseTab(1)
        this.Controls := Map()
        altShift := dialog.AddCheckbox("x26 y52 w570", "Переключать раскладку по левому Alt+Shift")
        altShift.Value := this.Config.AltShiftSwitch
        this.Controls["AltShiftSwitch"] := altShift
        dialog.AddText("x26 y76 w570 c555555", "Отключите Alt+Shift в настройках сочетаний клавиш для языков ввода Windows.")
        y := 108
        for property, label in Map("LayoutKey", "Исправить раскладку выделения / последнего слова",
            "CaseKey", "Сменить регистр выделения / последнего слова",
            "InvertCaseKey", "Инвертировать регистр: аБв → АбВ", "MenuKey", "Открыть поиск шаблонов") {
            dialog.AddText(Format("x26 y{} w250 h36", y), label)
            this.Controls[property] := KweetyShortcut(dialog, this.Config.%property%, Format("x286 y{} w204", y))
            y += 42
        }
        this.Tabs.UseTab(2)
        this.Regular := this.AddHistory(this.Config.HistoryBindings, 82)
        this.Tabs.UseTab(3)
        dialog.AddText("x26 y52", "Копировать в отдельную историю")
        this.Controls["AlternateCopyKey"] := KweetyShortcut(dialog, this.Config.AlternateCopyKey, "x265 y48 w225")
        this.Alternate := this.AddHistory(this.Config.AlternateHistoryBindings, 118)
        this.Tabs.UseTab()
        this.SaveButton := dialog.AddButton("x12 y352 w140", "Сохранить")
        this.CancelButton := dialog.AddButton("x162 y352 w140", "Отмена")
        this.SaveButton.OnEvent("Click", (*) => this.Save())
        this.CancelButton.OnEvent("Click", (*) => this.Close())
        dialog.OnEvent("Close", (*) => this.Close())
        dialog.OnEvent("Escape", (*) => this.Close())
        dialog.OnEvent("Size", this.Resize.Bind(this))
        app.Window.Opt("+Disabled")
        dialog.Show("w660 h400" (app.Testing ? " Hide" : ""))
        dialog.GetClientPos(, , &width, &height)
        this.Resize(dialog, 0, width, height)
    }

    AddHistory(bindings, top) {
        dialog := this.Dialog
        dialog.AddText(Format("x26 y{} w540 c555555", top - 27), "1 — последняя запись, 2 — предпоследняя.")
        list := dialog.AddListView(Format("x26 y{} w608 h150 -Multi NoSortHdr", top), ["Номер записи", "Сочетание"])
        list.ModifyCol(1, "116 Integer")
        for binding in bindings
            list.Add(, binding.Index, KweetyShortcut.LabelFor(binding.Key, "Не назначено"))
        add := dialog.AddButton("x26 y+8 w42", "+")
        remove := dialog.AddButton("x+6 yp w42", "−")
        edit := dialog.AddButton("x+8 yp w100", "Изменить…")
        history := {Bindings: bindings, List: list, Top: top, Add: add, Remove: remove, Edit: edit}
        add.OnEvent("Click", (*) => this.EditBinding(history, 0))
        remove.OnEvent("Click", (*) => this.RemoveBinding(history))
        edit.OnEvent("Click", (*) => this.EditBinding(history, list.GetNext()))
        list.OnEvent("DoubleClick", (control, row) => row ? this.EditBinding(history, row) : 0)
        list.OnEvent("ItemSelect", (*) => this.UpdateSelection(history))
        this.UpdateSelection(history)
        return history
    }

    Resize(dialog, state, width, height) {
        if state = -1
            return
        this.Tabs.Move(, , width - 24, height - 66)
        for history in [this.Regular, this.Alternate] {
            history.List.Move(, , width - 52, height - history.Top - 114)
            history.List.ModifyCol(2, width - 192)
            for button in [history.Add, history.Remove, history.Edit]
                button.Move(, height - 106)
        }
        this.SaveButton.Move(, height - 42)
        this.CancelButton.Move(, height - 42)
    }

    UpdateSelection(history) {
        selected := !!history.List.GetNext()
        history.Remove.Enabled := selected
        history.Edit.Enabled := selected
    }

    NextIndex(history) {
        if !history.Bindings.Length
            return history = this.Regular ? 2 : 1
        used := Map()
        for binding in history.Bindings
            used[binding.Index] := true
        start := history.Bindings[-1].Index
        Loop 20 {
            index := Mod(start + A_Index - 1, 20) + 1
            if !used.Has(index)
                return index
        }
        return start
    }

    EditBinding(history, row) {
        binding := row ? history.Bindings[row] : {Index: this.NextIndex(history), Key: ""}
        dialog := Gui("+Owner" this.Dialog.Hwnd, row ? "Изменить сочетание" : "Добавить сочетание")
        dialog.SetFont("s10", "Segoe UI")
        dialog.Opt("+OwnDialogs")
        dialog.AddText("xm", "Номер записи (1–20)")
        index := dialog.AddEdit("x+12 yp-3 w64 Number", binding.Index)
        shortcut := KweetyShortcut(dialog, binding.Key, "xm y+12 w300")
        close := (*) => (this.Dialog.Opt("-Disabled"), dialog.Destroy())
        dialog.AddButton("xm y+12 w120", "Готово").OnEvent("Click",
            (*) => this.SaveBinding(history, row, index, shortcut, close))
        dialog.AddButton("x+8 w120", "Отмена").OnEvent("Click", close)
        dialog.OnEvent("Close", close)
        dialog.OnEvent("Escape", close)
        this.Dialog.Opt("+Disabled")
        dialog.Show()
    }

    SaveBinding(history, row, index, shortcut, close) {
        try binding := {Index: KweetyStore.HistoryIndex(index.Value), Key: shortcut.Value}
        catch as err {
            MsgBox(err.Message, "Горячие клавиши", "Icon!")
            return
        }
        this.SetBinding(history, row, binding)
        close.Call()
        history.List.Focus()
    }

    SetBinding(history, row, binding) {
        list := history.List
        label := KweetyShortcut.LabelFor(binding.Key, "Не назначено")
        if row {
            history.Bindings[row] := binding
            list.Modify(row, , binding.Index, label)
        } else {
            history.Bindings.Push(binding)
            row := list.Add(, binding.Index, label)
        }
        list.Modify(row, "Select Focus Vis")
        this.UpdateSelection(history)
    }

    RemoveBinding(history) {
        row := history.List.GetNext()
        if !row
            return
        history.Bindings.RemoveAt(row)
        history.List.Delete(row)
        if history.Bindings.Length
            history.List.Modify(Min(row, history.Bindings.Length), "Select Focus Vis")
        this.UpdateSelection(history)
    }

    Save() {
        try {
            for property, control in this.Controls
                this.Config.%property% := control.Value
        } catch as err {
            MsgBox(err.Message, "Горячие клавиши", "Icon!")
            return
        }
        if this.App.Persist(this.Config)
            this.Close()
    }

    Close() {
        this.App.Window.Opt("-Disabled")
        this.Dialog.Destroy()
        this.App.Show()
    }
}
