#Requires AutoHotkey v2.0

class KweetyCore {
    static UsesClipboardFields(item) => item.HasOwnProp("ClipboardFields") && item.ClipboardFields
    static ClipboardFallbackMode(item) => item.HasOwnProp("ClipboardFallbackMode") ? item.ClipboardFallbackMode : 1
    static ClipboardFallbackText(item) => item.HasOwnProp("ClipboardFallbackText") ? item.ClipboardFallbackText : ""

    static ClipboardFields(item) {
        fields := [], pos := 1
        if !this.UsesClipboardFields(item)
            return fields
        while RegExMatch(item.Text, "\{\{(?:clipboard(?::([1-9]|1[0-9]|20))?|alternate:([1-9]|1[0-9]|20))\}\}", &match, pos) {
            source := match[2] != "" ? "alternate" : match[1] != "" ? "history" : "current"
            index := source = "current" ? 0 : Integer(source = "alternate" ? match[2] : match[1])
            fields.Push({Pos: match.Pos, Len: match.Len, Source: source, Index: index, Token: match[0]})
            pos := match.Pos + match.Len
        }
        return fields
    }

    static ResolveClipboardFields(item, fields, read) {
        text := item.Text, mode := this.ClipboardFallbackMode(item)
        values := [], cache := Map(), result := "", pos := 1, length := StrLen(text)
        for field in fields {
            if !cache.Has(field.Token) {
                value := read.Call(field.Source, field.Index)
                if value = "" {
                    if mode = 2
                        value := field.Token
                    else if mode = 3
                        value := this.ClipboardFallbackText(item)
                }
                cache[field.Token] := StrReplace(StrReplace(value, "`r`n", "`n"), "`r", "`n")
            }
            value := cache[field.Token]
            length += StrLen(value) - field.Len
            if StrLen(result) + field.Pos - pos + StrLen(value) > 50000
                throw Error("Текст с подстановками слишком длинный: максимум 50 000 символов.")
            result .= SubStr(text, pos, field.Pos - pos) value
            values.Push(value)
            pos := field.Pos + field.Len
        }
        if length > 50000
            throw Error("Текст с подстановками слишком длинный: максимум 50 000 символов.")
        return {Text: result SubStr(text, pos), Values: values}
    }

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
            if StrLen(this.ClipboardFallbackText(item)) > 50000
                throw Error("Запасной текст слишком длинный: максимум 50 000 символов.")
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
    static HistoryIndex(value) {
        if !RegExMatch(value, "^\d+$") || Integer(value) < 1 || Integer(value) > 20
            throw Error("Номер записи буфера должен быть от 1 до 20.")
        return Integer(value)
    }

    static Defaults() => {Enabled: 1, Immediate: 0, FastPaste: 1, Space: 1, Enter: 1, Tab: 0,
        HistoryBindings: [{Index: 2, Key: ""}], AlternateHistoryBindings: [{Index: 1, Key: "!v"}],
        AlternateCopyKey: "!c",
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
        settings := data["Kweety"]
        cfg.HistoryBindings := this.LoadHistoryBindings(settings, "History")
        defaults := this.Defaults()
        for property in ["LayoutKey", "CaseKey", "InvertCaseKey", "MenuKey"]
            cfg.%property% := data["Kweety"].Has(property) ? KweetyCore.Decode(data["Kweety"][property]) : defaults.%property%
        ; Remove defaults assigned by 0.2.0 once; retain custom or later opt-in keys.
        if !data["Kweety"].Has("HotkeysOptIn") {
            for property, oldDefault in Map("LayoutKey", "^!l", "CaseKey", "^!u", "MenuKey", "^!Space")
                if StrLower(cfg.%property%) == StrLower(oldDefault)
                    cfg.%property% := ""
        }
        usedKeys := Map()
        for property in ["LayoutKey", "CaseKey", "InvertCaseKey", "MenuKey"]
            usedKeys[StrLower(cfg.%property%)] := true
        for binding in cfg.HistoryBindings
            usedKeys[StrLower(binding.Key)] := true
        cfg.AlternateCopyKey := this.LoadAlternateKey(settings, "AlternateCopyKey", defaults.AlternateCopyKey, usedKeys)
        cfg.AlternateHistoryBindings := settings.Has("AlternateHistoryCount")
            ? this.LoadHistoryBindings(settings, "AlternateHistory")
            : [{Index: this.HistoryIndex(settings.Get("AlternateHistoryIndex", 1)),
                Key: this.LoadAlternateKey(settings, "AlternatePasteKey", defaults.AlternateHistoryBindings[1].Key, usedKeys)}]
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
            if data[section].Has("ClipboardFields")
                cfg.Items[-1].ClipboardFields := data[section]["ClipboardFields"] = "1"
            if data[section].Has("ClipboardFallbackMode") {
                mode := this.Read(data, section, "ClipboardFallbackMode")
                if !RegExMatch(mode, "^[123]$")
                    throw Error("Повреждена настройка: " section "/ClipboardFallbackMode")
                cfg.Items[-1].ClipboardFallbackMode := Integer(mode)
            }
            if data[section].Has("ClipboardFallbackText")
                cfg.Items[-1].ClipboardFallbackText := KweetyCore.Decode(data[section]["ClipboardFallbackText"])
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

    static LoadHistoryBindings(settings, prefix) {
        bindings := []
        countProperty := prefix "Count"
        if settings.Has(countProperty) {
            count := settings[countProperty]
            if !RegExMatch(count, "^\d+$") || Integer(count) > settings.Count
                throw Error("Некорректное количество клавиш истории.")
            Loop Integer(count)
                bindings.Push({Index: this.HistoryIndex(settings[prefix "Index" A_Index]),
                    Key: KweetyCore.Decode(settings[prefix "Key" A_Index])})
        } else {
            ; Old settings always wrote three slots, including stock placeholders.
            Loop 3 {
                key := KweetyCore.Decode(settings.Get("HistoryKey" A_Index, ""))
                index := this.HistoryIndex(settings.Get("HistoryIndex" A_Index, A_Index + 1))
                if key != "" || index != A_Index + 1
                    bindings.Push({Index: index, Key: key})
            }
            if !bindings.Length
                bindings.Push({Index: 2, Key: ""})
        }
        return bindings
    }

    static LoadAlternateKey(settings, property, defaultKey, usedKeys) {
        if settings.Has(property)
            return KweetyCore.Decode(settings[property])
        ; Older configurations already using a new default keep their shortcut.
        occupied := usedKeys.Has(defaultKey) || usedKeys.Has(KweetyCore.Aliases(defaultKey)[2])
            || usedKeys.Has(Format("!vk{:02x}", Ord(StrUpper(SubStr(defaultKey, 2)))))
        return occupied ? "" : defaultKey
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
        defaults := this.Defaults()
        for prefix in ["History", "AlternateHistory"] {
            property := prefix "Bindings"
            bindings := cfg.HasOwnProp(property) ? cfg.%property% : defaults.%property%
            content .= prefix "Count=" bindings.Length "`r`n"
            for row, binding in bindings
                content .= prefix "Key" row "=" KweetyCore.Encode(binding.Key) "`r`n"
                    . prefix "Index" row "=" this.HistoryIndex(binding.Index) "`r`n"
        }
        for property in ["LayoutKey", "CaseKey", "InvertCaseKey", "MenuKey", "AlternateCopyKey"]
            content .= property "=" KweetyCore.Encode(cfg.HasOwnProp(property) ? cfg.%property% : defaults.%property%) "`r`n"
        excluded := ""
        if cfg.HasOwnProp("Excluded")
            for rule in cfg.Excluded
                excluded .= (excluded = "" ? "" : "`n") rule
        content .= "Excluded=" KweetyCore.Encode(excluded) "`r`n"
        for i, item in cfg.Items {
            content .= "`r`n[Snippet" i "]`r`nTrigger=" item.Trigger "`r`nText=" KweetyCore.Encode(item.Text) "`r`n"
            content .= "Formatting=" (item.HasOwnProp("Formatting") && item.Formatting ? 1 : 0) "`r`n"
            if KweetyCore.UsesClipboardFields(item)
                content .= "ClipboardFields=1`r`n"
            fallbackMode := KweetyCore.ClipboardFallbackMode(item)
            if fallbackMode != 1
                content .= "ClipboardFallbackMode=" fallbackMode "`r`n"
            fallbackText := KweetyCore.ClipboardFallbackText(item)
            if fallbackText != ""
                content .= "ClipboardFallbackText=" KweetyCore.Encode(fallbackText) "`r`n"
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
