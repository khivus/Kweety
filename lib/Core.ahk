#Requires AutoHotkey v2.0

class KweetyCore {
    static Aliases(trigger) {
        en := "qwertyuiop[]asdfghjkl;'zxcvbnm,.``"
        ru := "йцукенгшщзхъфывапролджэячсмитьбюё"
        trigger := StrLower(trigger)
        alternate := ""
        Loop Parse trigger {
            ch := A_LoopField
            if p := InStr(en, ch, true)
                alternate .= SubStr(ru, p, 1)
            else if p := InStr(ru, ch, true)
                alternate .= SubStr(en, p, 1)
            else
                alternate .= ch
        }
        return alternate = trigger ? [trigger] : [trigger, alternate]
    }

    static Validate(items) {
        used := Map()
        for item in items {
            if StrLen(item.Trigger) > 40 || !RegExMatch(item.Trigger, "^[\p{L}0-9_-]*\z")
                throw Error("Введите сокращение длиной до 40 символов. Разрешены буквы, цифры 0–9, _ и -.")
            if item.Text = ""
                throw Error("Введите текст для подстановки.")
            if StrLen(item.Text) > 50000
                throw Error("Текст слишком длинный: максимум 50 000 символов.")
            for property in ["Rtf", "Html"]
                if item.HasOwnProp(property) && StrLen(item.%property%) > 4000000
                    throw Error("Слишком большой объём оформления шаблона.")
            if item.Trigger = ""
                continue
            for alias in this.Aliases(item.Trigger) {
                if used.Has(alias)
                    throw Error("Сокращение «" item.Trigger "» совпадает с «" used[alias] "» в одной из раскладок.")
                used[alias] := item.Trigger
            }
        }
    }

    ; Separate text from keystrokes: literal braces and !^+# never become commands.
    static Plan(value) {
        value := StrReplace(StrReplace(value, "`r`n", "`n"), "`r", "`n")
        result := []
        for i, line in StrSplit(value, "`n") {
            if i > 1
                result.Push({Kind: "key", Value: "+{Enter}"})
            if line != ""
                result.Push({Kind: "text", Value: line})
        }
        return result
    }

    ; Compile once when templates change, not while the user is typing.
    ; Explicit Unicode tokens keep template content out of Send's command syntax.
    static CompileSend(value) {
        result := ""
        for step in this.Plan(value) {
            if step.Kind = "key" {
                result .= step.Value
                continue
            }
            Loop Parse step.Value {
                ch := A_LoopField
                if ch = "`t"
                    result .= "{U+0009}"
                else
                    result .= "{U+" Format("{:04X}", Ord(ch)) "}"
            }
        }
        return result
    }

    static CompileBatches(value) {
        batches := [], current := "", count := 0
        for step in this.Plan(value) {
            if step.Kind = "key" {
                if count >= 128 {
                    batches.Push(current)
                    current := "", count := 0
                }
                current .= step.Value
                count += 1
                continue
            }
            Loop Parse step.Value {
                code := Ord(A_LoopField)
                ; Keep UTF16 surrogate pairs together at a batch boundary.
                if count >= 128 && !(code >= 0xDC00 && code <= 0xDFFF) {
                    batches.Push(current)
                    current := "", count := 0
                }
                current .= "{U+" Format("{:04X}", code) "}"
                count += 1
            }
        }
        if current != ""
            batches.Push(current)
        return batches
    }

    static Encode(value) {
        buf := Buffer(StrPut(value, "UTF-8"))
        len := StrPut(value, buf, "UTF-8") - 1
        hex := ""
        Loop len
            hex .= Format("{:02X}", NumGet(buf, A_Index - 1, "UChar"))
        return hex
    }

    static Decode(hex) {
        if Mod(StrLen(hex), 2) || RegExMatch(hex, "[^0-9A-Fa-f]")
            throw Error("Повреждён текст в файле настроек.")
        buf := Buffer(StrLen(hex) // 2 + 1, 0)
        Loop StrLen(hex) // 2
            NumPut("UChar", Integer("0x" SubStr(hex, A_Index * 2 - 1, 2)), buf, A_Index - 1)
        return StrGet(buf, "UTF-8")
    }
}

class KweetyStore {
    static Defaults() => {Enabled: 1, Immediate: 0, FastPaste: 1, Space: 1, Enter: 1, Tab: 0,
        HistoryKey1: "", HistoryKey2: "", HistoryKey3: "", HistoryIndex1: 2, HistoryIndex2: 3, HistoryIndex3: 4,
        LayoutKey: "", CaseKey: "", InvertCaseKey: "", MenuKey: "", AltShiftSwitch: 0, Excluded: [],
        Items: [{Trigger: "fff", Text: "тестовый текст"}]}

    static Load(path) {
        if !FileExist(path)
            return this.Defaults()
        ; Parse the file ourselves: Windows INI APIs truncate very long values.
        data := Map()
        section := ""
        for line in StrSplit(FileRead(path), "`n", "`r") {
            if line = ""
                continue
            if RegExMatch(line, "^\[([^\]]+)\]$", &match) {
                section := match[1]
                if data.Has(section)
                    throw Error("Повторный раздел настроек: " section)
                data[section] := Map()
            } else {
                p := InStr(line, "=")
                if !p || !data.Has(section)
                    throw Error("Повреждён файл настроек.")
                key := SubStr(line, 1, p - 1)
                if data[section].Has(key)
                    throw Error("Повторная настройка: " key)
                data[section][key] := SubStr(line, p + 1)
            }
        }
        if !InStr("|1|2|", "|" this.Read(data, "Kweety", "Version") "|")
            throw Error("Неизвестный формат настроек. Файл: " path)
        cfg := {Items: []}
        for name in ["Enabled", "Space", "Enter", "Tab"] {
            value := this.Read(data, "Kweety", name)
            if value != "0" && value != "1"
                throw Error("Повреждена настройка: " name)
            cfg.%name% := Integer(value)
        }
        fastPaste := data["Kweety"].Has("FastPaste") ? this.Read(data, "Kweety", "FastPaste") : "1"
        if fastPaste != "0" && fastPaste != "1"
            throw Error("Повреждена настройка: FastPaste")
        cfg.FastPaste := Integer(fastPaste)
        immediate := data["Kweety"].Has("Immediate") ? data["Kweety"]["Immediate"] : "0"
        if immediate != "0" && immediate != "1"
            throw Error("Повреждена настройка: Immediate")
        cfg.Immediate := Integer(immediate)
        altShift := data["Kweety"].Has("AltShiftSwitch") ? data["Kweety"]["AltShiftSwitch"] : "0"
        if altShift != "0" && altShift != "1"
            throw Error("Повреждена настройка: AltShiftSwitch")
        cfg.AltShiftSwitch := Integer(altShift)
        Loop 3 {
            key := "HistoryKey" A_Index, index := "HistoryIndex" A_Index
            cfg.%key% := data["Kweety"].Has(key) ? KweetyCore.Decode(data["Kweety"][key]) : ""
            value := data["Kweety"].Has(index) ? data["Kweety"][index] : A_Index + 1
            if !RegExMatch(value, "^\d+$") || Integer(value) < 1 || Integer(value) > 20
                throw Error("Номер записи буфера должен быть от 1 до 20.")
            cfg.%index% := Integer(value)
        }
        defaults := this.Defaults()
        for property in ["LayoutKey", "CaseKey", "InvertCaseKey", "MenuKey"]
            cfg.%property% := data["Kweety"].Has(property) ? KweetyCore.Decode(data["Kweety"][property]) : defaults.%property%
        ; Remove defaults assigned by 0.2.0 once; retain custom or later opt-in keys.
        if !data["Kweety"].Has("HotkeysOptIn") {
            for property, oldDefault in Map("LayoutKey", "^!l", "CaseKey", "^!u", "MenuKey", "^!Space")
                if StrLower(cfg.%property%) == StrLower(oldDefault)
                    cfg.%property% := ""
        }
        cfg.Excluded := []
        if data["Kweety"].Has("Excluded") {
            for rule in StrSplit(KweetyCore.Decode(data["Kweety"]["Excluded"]), "`n", "`r")
                if Trim(rule) != ""
                    cfg.Excluded.Push(Trim(rule))
        }
        if !(cfg.HasOwnProp("Immediate") && cfg.Immediate) && !cfg.Space && !cfg.Enter && !cfg.Tab
            throw Error("В настройках не выбрана клавиша замены.")
        count := this.Read(data, "Kweety", "Count")
        if !RegExMatch(count, "^\d+$") || Integer(count) > 1000
            throw Error("Повреждён список сокращений.")
        Loop Integer(count) {
            section := "Snippet" A_Index
            cfg.Items.Push({Trigger: this.Read(data, section, "Trigger"),
                Text: KweetyCore.Decode(this.Read(data, section, "Text"))})
            cfg.Items[-1].Formatting := data[section].Has("Formatting") && data[section]["Formatting"] = "1"
            if data[section].Has("InsertMode") {
                mode := this.Read(data, section, "InsertMode")
                if !RegExMatch(mode, "^[123]$")
                    throw Error("Повреждена настройка: " section "/InsertMode")
                cfg.Items[-1].InsertMode := Integer(mode)
            }
            for property in ["Rtf", "Html"]
                if data[section].Has(property)
                    cfg.Items[-1].%property% := KweetyCore.Decode(data[section][property])
        }
        for item in cfg.Items {
            if item.Trigger = "fff" && item.Text == "Привет это тестовое сообщение"
                && !item.HasOwnProp("Rtf") && !item.HasOwnProp("Html")
                item.Text := "тестовый текст"
        }
        KweetyCore.Validate(cfg.Items)
        return cfg
    }

    static Read(data, section, key) {
        if !data.Has(section) || !data[section].Has(key)
            throw Error("Отсутствует настройка: " section "/" key)
        return data[section][key]
    }

    static ArchiveForReset(path) {
        if !FileExist(path)
            return ""
        stem := path ".reset-" A_Now
        archive := stem ".ini"
        while FileExist(archive)
            archive := stem "-" A_Index ".ini"
        FileMove(path, archive)
        return archive
    }

    static Save(path, cfg) {
        KweetyCore.Validate(cfg.Items)
        if cfg.Items.Length > 1000
            throw Error("Можно сохранить не более 1000 шаблонов.")
        if !(cfg.HasOwnProp("Immediate") && cfg.Immediate) && !cfg.Space && !cfg.Enter && !cfg.Tab
            throw Error("Выберите хотя бы одну клавишу замены.")
        SplitPath(path, , &dir)
        DirCreate(dir)
        content := "[Kweety]`r`nVersion=2`r`nHotkeysOptIn=1`r`nCount=" cfg.Items.Length "`r`n"
        for name in ["Enabled", "FastPaste", "Space", "Enter", "Tab"]
            content .= name "=" cfg.%name% "`r`n"
        content .= "Immediate=" (cfg.HasOwnProp("Immediate") && cfg.Immediate ? 1 : 0) "`r`n"
        content .= "AltShiftSwitch=" (cfg.HasOwnProp("AltShiftSwitch") && cfg.AltShiftSwitch ? 1 : 0) "`r`n"
        Loop 3 {
            key := "HistoryKey" A_Index, index := "HistoryIndex" A_Index
            value := cfg.HasOwnProp(index) ? cfg.%index% : A_Index + 1
            if !IsInteger(value) || value < 1 || value > 20
                throw Error("Номер записи буфера должен быть от 1 до 20.")
            content .= key "=" KweetyCore.Encode(cfg.HasOwnProp(key) ? cfg.%key% : "") "`r`n" index "=" value "`r`n"
        }
        defaults := this.Defaults()
        for property in ["LayoutKey", "CaseKey", "InvertCaseKey", "MenuKey"]
            content .= property "=" KweetyCore.Encode(cfg.HasOwnProp(property) ? cfg.%property% : defaults.%property%) "`r`n"
        excluded := ""
        if cfg.HasOwnProp("Excluded")
            for rule in cfg.Excluded
                excluded .= (excluded = "" ? "" : "`n") rule
        content .= "Excluded=" KweetyCore.Encode(excluded) "`r`n"
        for i, item in cfg.Items {
            content .= "`r`n[Snippet" i "]`r`nTrigger=" item.Trigger "`r`nText=" KweetyCore.Encode(item.Text) "`r`n"
            content .= "Formatting=" (item.HasOwnProp("Formatting") && item.Formatting ? 1 : 0) "`r`n"
            if item.HasOwnProp("InsertMode") && item.InsertMode != 1 {
                if item.InsertMode != 2 && item.InsertMode != 3
                    throw Error("Некорректный способ вставки шаблона.")
                content .= "InsertMode=" item.InsertMode "`r`n"
            }
            for property in ["Rtf", "Html"]
                if item.HasOwnProp(property) && item.%property% != ""
                    content .= property "=" KweetyCore.Encode(item.%property%) "`r`n"
        }
        temp := path ".tmp"
        try {
            file := FileOpen(temp, "w", "UTF-16")
            file.Write(content)
            file.Close()
            if FileExist(path)
                FileCopy(path, path ".bak", true)
            FileMove(temp, path, true)
        } finally {
            if FileExist(temp)
                FileDelete(temp)
        }
    }
}
