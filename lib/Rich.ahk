#Requires AutoHotkey v2.0

class KweetyRich {
    static Escape(text) => StrReplace(StrReplace(StrReplace(StrReplace(text, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"), '"', "&quot;")

    static LinkUrl(url) {
        url := Trim(url)
        if !RegExMatch(url, 'i)^(?:(?:https?|ftp)://|mailto:|tel:)[^\s\x00-\x1f\x7f"<>\\]+$')
            return ""
        return RegExReplace(url, "i)^[a-z]+", "$L0")
    }

    static RtfText(text) {
        out := ""
        Loop Parse StrReplace(text, "`r") {
            ch := A_LoopField, code := Ord(ch)
            if ch = "`n"
                out .= "\par "
            else if ch = "`t"
                out .= "\tab "
            else if ch = "\" || ch = "{" || ch = "}"
                out .= "\" ch
            else if code > 127
                out .= "\u" (code > 32767 ? code - 65536 : code) "?"
            else
                out .= ch
        }
        return out
    }

    static FromRuns(runs) {
        colors := Map(), table := "", body := "", html := "", plain := "", previousUrl := ""
        for run in runs {
            url := run.HasOwnProp("Url") ? this.LinkUrl(run.Url) : ""
            if !(url == previousUrl) {
                if previousUrl != "" {
                    body .= "}}"
                    html .= "</a>"
                }
                if url != "" {
                    ; RichEdit converts a field with identical label and target into an autoURL.
                    ; Using equivalent scheme casing retains the exact pasted range as a field.
                    target := run.Text == url ? RegExReplace(url, "^[a-z]+", "$U0") : url
                    body .= '{\field{\*\fldinst HYPERLINK "' this.RtfText(target) '"}{\fldrslt '
                    html .= '<a href="' this.Escape(url) '">'
                }
                previousUrl := url
            }
            color := StrUpper(run.Color)
            if !RegExMatch(color, "^[0-9A-F]{6}$")
                color := "000000"
            if !colors.Has(color) {
                colors[color] := colors.Count + 1
                table .= "\red" Integer("0x" SubStr(color, 1, 2)) "\green" Integer("0x" SubStr(color, 3, 2)) "\blue" Integer("0x" SubStr(color, 5, 2)) ";"
            }
            body .= "\cf" colors[color] "\b" (!!run.Bold) "\i" (!!run.Italic) "\ul" (!!run.Underline) " " this.RtfText(run.Text)
            style := "color:#" color ";font-weight:" (run.Bold ? "bold" : "normal") ";font-style:" (run.Italic ? "italic" : "normal") ";text-decoration:" (run.Underline ? "underline" : "none") ";"
            escaped := this.Escape(StrReplace(run.Text, "`r"))
            escaped := StrReplace(StrReplace(StrReplace(escaped, " ", "&nbsp;"), "`t", "&#9;"), "`n", "<br>")
            html .= '<span style="' style '">' escaped '</span>'
            plain .= run.Text
        }
        if previousUrl != "" {
            body .= "}}"
            html .= "</a>"
        }
        return {Text: plain, Rtf: "{\rtf1\ansi\deff0\uc1{\fonttbl{\f0 Segoe UI;}}{\colortbl;" table "}\f0\fs20 " body "}", Html: '<div style="white-space:pre-wrap">' html '</div>'}
    }

    static SubstituteClipboardFields(item, fields, resolved) {
        runs := this.HtmlRuns(item.Html), result := [], original := ""
        for run in runs
            original .= run.Text
        if !(original == item.Text)
            throw Error("Не удалось прочитать оформление шаблона. Откройте и сохраните его заново.")

        pos := 1, start := 1, fieldIndex := 1
        for run in runs {
            end := start + StrLen(run.Text)
            while fieldIndex <= fields.Length && fields[fieldIndex].Pos < end {
                field := fields[fieldIndex]
                if field.Pos > pos {
                    part := run.Clone()
                    part.Text := SubStr(run.Text, pos - start + 1, field.Pos - pos)
                    result.Push(part)
                }
                if resolved.Values[fieldIndex] != "" {
                    part := run.Clone()
                    part.Text := resolved.Values[fieldIndex]
                    result.Push(part)
                }
                pos := field.Pos + field.Len
                fieldIndex += 1
            }
            if pos < end {
                part := run.Clone()
                part.Text := SubStr(run.Text, pos - start + 1)
                result.Push(part)
                pos := end
            }
            start := end
        }
        return this.FromRuns(result)
    }

    static Preview(item) {
        runs := this.HtmlRuns(item.Html)
        for run in runs
            run.Text := StrReplace(StrReplace(StrReplace(run.Text, "`r`n", "`n"), "`r", "`n"), "`n", " ↵ ")
        return this.FromRuns(runs)
    }

    static ClipboardHtml(fragment) {
        prefix := "<html><body><!--StartFragment-->", suffix := "<!--EndFragment--></body></html>"
        header := "Version:1.0`r`nStartHTML:{:010}`r`nEndHTML:{:010}`r`nStartFragment:{:010}`r`nEndFragment:{:010}`r`n"
        base := StrPut(Format(header, 0, 0, 0, 0), "UTF-8") - 1
        start := base + StrPut(prefix, "UTF-8") - 1
        finish := start + StrPut(fragment, "UTF-8") - 1
        return Format(header, base, finish + StrPut(suffix, "UTF-8") - 1, start, finish) prefix fragment suffix
    }

    static Entities(text) {
        entities := Map("amp", "&", "lt", "<", "gt", ">", "quot", '"', "apos", "'", "nbsp", " ", "ndash", "–", "mdash", "—", "hellip", "…", "copy", "©", "reg", "®", "euro", "€", "laquo", "«", "raquo", "»", "bull", "•", "trade", "™", "lsquo", "‘", "rsquo", "’", "ldquo", "“", "rdquo", "”")
        out := "", pos := 1
        while RegExMatch(text, "&(#x[0-9a-f]+|#\d+|[a-z]+);", &m, pos) {
            out .= SubStr(text, pos, m.Pos - pos)
            key := m[1], decoded := m[0]
            if entities.Has(key)
                decoded := entities[key]
            else if SubStr(key, 1, 1) = "#" {
                try decoded := Chr(SubStr(key, 2, 1) = "x" ? Integer("0x" SubStr(key, 3)) : Integer(SubStr(key, 2)))
            }
            out .= decoded
            pos := m.Pos + m.Len
        }
        return out SubStr(text, pos)
    }

    static HtmlRuns(html) {
        ; Parse a small, inert text-formatting subset. Never execute HTML/scripts.
        if RegExMatch(html, "is)<!--StartFragment-->(.*?)<!--EndFragment-->", &fragment)
            html := fragment[1]
        else if RegExMatch(html, "is)<body[^>]*>(.*?)</body>", &fragment)
            html := fragment[1]
        html := RegExReplace(html, "is)<(script|style|head)\b[^>]*>.*?</\1\s*>")
        html := RegExReplace(html, "s)<!--.*?-->")
        stack := [{Tag: "root", Color: "000000", Bold: false, Italic: false, Underline: false, Url: ""}], runs := []
        pos := 1, previousBreak := true
        while RegExMatch(html, 's)<(?:[^>"\x27]|"[^"]*"|\x27[^\x27]*\x27)*>|[^<]+', &m, pos) {
            token := m[0], pos := m.Pos + m.Len
            if SubStr(token, 1, 1) != "<" {
                text := this.Entities(token)
                if text != "" {
                    run := stack[-1].Clone(), run.Text := text
                    runs.Push(run)
                    previousBreak := SubStr(text, -1) = "`n"
                }
                continue
            }
            if !RegExMatch(token, "i)^<\s*(/?)\s*([a-z0-9]+)", &tagMatch)
                continue
            tag := StrLower(tagMatch[2]), closing := tagMatch[1] = "/"
            if tag = "br" {
                run := stack[-1].Clone(), run.Text := "`n", runs.Push(run), previousBreak := true
                continue
            }
            if closing {
                moreContent := !RegExMatch(SubStr(html, pos), "is)^\s*(?:</[^>]+>\s*)*$")
                if InStr("|p|div|li|blockquote|h1|h2|h3|", "|" tag "|") && !previousBreak && moreContent {
                    run := stack[-1].Clone(), run.Text := "`n", runs.Push(run), previousBreak := true
                }
                Loop stack.Length - 1 {
                    index := stack.Length - A_Index + 1
                    if stack[index].Tag = tag {
                        while stack.Length >= index
                            stack.Pop()
                        break
                    }
                }
                continue
            }
            if InStr("|img|meta|link|input|hr|wbr|", "|" tag "|")
                continue
            if stack.Length > 128
                throw Error("Слишком глубокая вложенность HTML.")
            style := stack[-1].Clone(), style.Tag := tag
            if tag = "a" {
                style.Url := ""
                attrPos := tagMatch.Len + 1
                while RegExMatch(token, 'i)\s+([^\s=/>]+)(?:\s*=\s*(?:"([^"]*)"|\x27([^\x27]*)\x27|([^\s>]+)))?', &attr, attrPos) {
                    if StrLower(attr[1]) = "href" {
                        style.Url := this.LinkUrl(this.Entities(attr[2] attr[3] attr[4]))
                        break
                    }
                    attrPos := attr.Pos + attr.Len
                }
                if style.Url != "" {
                    style.Color := "0563C1"
                    style.Underline := true
                }
            }
            if tag = "b" || tag = "strong"
                style.Bold := true
            if tag = "i" || tag = "em"
                style.Italic := true
            if tag = "u"
                style.Underline := true
            if RegExMatch(token, "i)(?:^|[;\s`"'])color\s*[:=]\s*[`"']?\s*#([0-9a-f]{6}|[0-9a-f]{3})\b", &color) {
                value := color[1]
                style.Color := StrLen(value) = 3 ? SubStr(value, 1, 1) SubStr(value, 1, 1) SubStr(value, 2, 1) SubStr(value, 2, 1) SubStr(value, 3, 1) SubStr(value, 3, 1) : value
            } else if RegExMatch(token, "i)(?:[;\s`"'])color\s*:\s*rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)", &color)
                style.Color := Format("{:02X}{:02X}{:02X}", Min(255, Integer(color[1])), Min(255, Integer(color[2])), Min(255, Integer(color[3])))
            else if RegExMatch(token, "i)(?:[;\s`"'])color\s*[:=]\s*[`"']?\s*(red|black|blue|green|white)\b", &color)
                style.Color := Map("red", "FF0000", "black", "000000", "blue", "0000FF", "green", "008000", "white", "FFFFFF")[StrLower(color[1])]
            if RegExMatch(token, "i)font-weight\s*:\s*(bold|[6-9]00)")
                style.Bold := true
            else if RegExMatch(token, "i)font-weight\s*:\s*(normal|[1-5]00)")
                style.Bold := false
            if RegExMatch(token, "i)font-style\s*:\s*italic")
                style.Italic := true
            else if RegExMatch(token, "i)font-style\s*:\s*normal")
                style.Italic := false
            if RegExMatch(token, "i)text-decoration[^:]*:\s*[^;`"']*underline")
                style.Underline := true
            else if RegExMatch(token, "i)text-decoration[^:]*:\s*none")
                style.Underline := false
            stack.Push(style)
        }
        return runs
    }
}

class KweetyRichEdit {
    __New(gui, options, item) {
        DllCall("LoadLibrary", "Str", "Msftedit.dll", "Ptr")
        this.Control := gui.AddCustom("ClassRICHEDIT50W +0x00201144 +E0x200 " options)
        this.Hwnd := this.Control.Hwnd
        SendMessage(0x435, 50000, 0, this.Hwnd) ; EM_EXLIMITTEXT
        SendMessage(0x443, 0, 0xFFFFFF, this.Hwnd) ; EM_SETBKGNDCOLOR
        if item.HasOwnProp("Rtf") && item.Rtf != ""
            this.StreamIn(item.Rtf)
        else
            this.Control.Text := item.Text
        SendMessage(0xCD, 0, 0, this.Hwnd) ; EM_EMPTYUNDOBUFFER
        this.Initial := this.StreamOut()
    }

    Focus() => DllCall("SetFocus", "Ptr", this.Hwnd, "Ptr")
    Text => StrReplace(this.GetPlain(), "`r", "`n")
    ReplaceSelection(text) {
        SendMessage(0xC2, true, StrPtr(text), this.Hwnd) ; EM_REPLACESEL
        this.Focus()
    }
    Cut() => SendMessage(0x300, 0, 0, this.Hwnd) ; WM_CUT
    Copy() => SendMessage(0x301, 0, 0, this.Hwnd) ; WM_COPY
    Undo() => SendMessage(0xC7, 0, 0, this.Hwnd) ; EM_UNDO
    Redo() => SendMessage(0x454, 0, 0, this.Hwnd) ; EM_REDO

    Selection() {
        range := Buffer(8)
        SendMessage(0x434, 0, range, this.Hwnd) ; EM_EXGETSEL
        return {Start: NumGet(range, 0, "Int"), End: NumGet(range, 4, "Int")}
    }

    Select(start, end) {
        range := Buffer(8)
        NumPut("Int", start, "Int", end, range)
        SendMessage(0x437, 0, range, this.Hwnd) ; EM_EXSETSEL
    }

    SelectionFormat() {
        cf := Buffer(116, 0)
        NumPut("UInt", cf.Size, cf)
        SendMessage(0x43A, 1, cf, this.Hwnd) ; EM_GETCHARFORMAT, SCF_SELECTION
        return cf
    }

    CurrentColor() {
        cf := this.SelectionFormat()
        if !(NumGet(cf, 4, "UInt") & 0x40000000)
            return "" ; Mixed selection
        return NumGet(cf, 8, "UInt") & 0x40000000 ? "000000" : this.ColorHex(NumGet(cf, 20, "UInt"))
    }

    ColorHex(bgr) => Format("{:02X}{:02X}{:02X}", bgr & 255, (bgr >> 8) & 255, (bgr >> 16) & 255)

    WatchSelection(callback) {
        this.Control.OnNotify(0x702, (*) => (SetTimer(callback, -1), 0)) ; EN_SELCHANGE
        SendMessage(0x445, 0, SendMessage(0x43B, 0, 0, this.Hwnd) | 0x80000, this.Hwnd)
    }

    GetPlain(flags := 0) {
        ; Size for the whole document, including hidden hyperlink instructions.
        lengthRequest := Buffer(8)
        NumPut("UInt", 8, "UInt", 1200, lengthRequest) ; GTL_NUMCHARS, UTF-16
        length := SendMessage(0x45F, lengthRequest, 0, this.Hwnd) ; EM_GETTEXTLENGTHEX
        data := Buffer(Max(100004, 2 * (length + 1)), 0), request := Buffer(A_PtrSize = 8 ? 32 : 20, 0)
        NumPut("UInt", data.Size, "UInt", flags, "UInt", 1200, request)
        SendMessage(0x45E, request, data, this.Hwnd)
        return StrGet(data, "UTF-16")
    }
    Dirty() => !(this.StreamOut() == this.Initial)

    static StreamCallback(cookie, data, size, written) {
        state := ObjFromPtrAddRef(cookie)
        if state.Input {
            amount := Min(size, state.Buffer.Size - state.Offset)
            if amount
                DllCall("RtlMoveMemory", "Ptr", data, "Ptr", state.Buffer.Ptr + state.Offset, "UPtr", amount)
            state.Offset += amount
        } else {
            copy := Buffer(size)
            DllCall("RtlMoveMemory", "Ptr", copy, "Ptr", data, "UPtr", size)
            state.Chunks.Push(copy)
            amount := size
        }
        NumPut("UInt", amount, written)
        return 0
    }

    StreamIn(rtf, selection := false) {
        buf := Buffer(StrPut(rtf, "CP0") - 1)
        bytes := Buffer(buf.Size + 1)
        StrPut(rtf, bytes, "CP0")
        DllCall("RtlMoveMemory", "Ptr", buf, "Ptr", bytes, "UPtr", buf.Size)
        this.Stream({Input: true, Buffer: buf, Offset: 0}, 0x449, selection ? 0x8002 : 2)
    }

    StreamOut() {
        state := {Input: false, Chunks: []}
        this.Stream(state, 0x44A, 2)
        result := ""
        for chunk in state.Chunks
            result .= StrGet(chunk, chunk.Size, "CP0")
        return result
    }

    Stream(state, message, flags) {
        callback := CallbackCreate((cookie, data, size, written) => KweetyRichEdit.StreamCallback(cookie, data, size, written), "F", 4)
        ; RichEdit structures use 4-byte packing, including on x64.
        stream := Buffer(A_PtrSize * 2 + 4, 0)
        NumPut("Ptr", ObjPtr(state), stream, 0)
        NumPut("Ptr", callback, stream, A_PtrSize + 4)
        try {
            SendMessage(message, flags, stream, this.Hwnd)
            if NumGet(stream, A_PtrSize, "UInt")
                throw Error("Не удалось обработать форматированный текст.")
        } finally CallbackFree(callback)
    }

    Format(kind, value := "") {
        this.Focus()
        cf := this.SelectionFormat()
        if kind = "color" {
            NumPut("UInt", 0x40000000, cf, 4)
            NumPut("UInt", 0, cf, 8)
            rgb := Integer("0x" value)
            NumPut("UInt", ((rgb & 255) << 16) | (rgb & 0xFF00) | ((rgb >> 16) & 255), cf, 20)
        } else {
            flag := Map("bold", 1, "italic", 2, "underline", 4)[kind]
            enabled := (NumGet(cf, 4, "UInt") & NumGet(cf, 8, "UInt") & flag)
            NumPut("UInt", flag, cf, 4)
            NumPut("UInt", enabled ? 0 : flag, cf, 8)
        }
        SendMessage(0x444, 1, cf, this.Hwnd)
    }

    ReadLinkAt(text, index) {
        if !RegExMatch(text, 'i)\GHYPERLINK\s+"([^"]*)"', &link, index + 1)
            return false
        ; Selecting a hidden instruction character expands the selection to the whole link.
        this.Select(index + 1, index + 2)
        range := this.Selection()
        if range.Start = index && range.End > index + link.Len
            return {Start: index, End: range.End, LabelStart: index + link.Len, Url: KweetyRich.LinkUrl(link[1])}
        return false
    }

    Export() {
        selection := Buffer(8)
        SendMessage(0x434, 0, selection, this.Hwnd)
        text := this.GetPlain(4), runs := [], previous := "", url := "", labelStart := 0, linkEnd := 0
        range := Buffer(8), cf := Buffer(116, 0)
        SendMessage(0xB, 0, 0, this.Hwnd)
        try {
            Loop Parse text {
                index := A_Index - 1
                if index < labelStart
                    continue
                NumPut("Int", index, "Int", index + 1, range)
                SendMessage(0x437, 0, range, this.Hwnd)
                NumPut("UInt", 116, cf)
                SendMessage(0x43A, 1, cf, this.Hwnd)
                effects := NumGet(cf, 8, "UInt"), color := NumGet(cf, 20, "UInt")
                if index >= linkEnd
                    url := ""
                if A_LoopField = "H" && (effects & 0x800020) = 0x800020 && (link := this.ReadLinkAt(text, index)) {
                    labelStart := link.LabelStart, linkEnd := link.End, url := link.Url
                    continue
                }
                if effects & 0x100
                    continue
                if effects & 0x40000000
                    color := 0
                rgb := Format("{:02X}{:02X}{:02X}", color & 255, (color >> 8) & 255, (color >> 16) & 255)
                signature := rgb ":" (effects & 7) ":" url
                if !(signature == previous) {
                    runs.Push({Text: "", Color: rgb, Bold: !!(effects & 1), Italic: !!(effects & 2), Underline: !!(effects & 4), Url: url})
                    previous := signature
                }
                ; RichEdit character positions count a paragraph break as one CR.
                runs[-1].Text .= A_LoopField = "`r" ? "`n" : A_LoopField
            }
        } finally {
            SendMessage(0x437, 0, selection, this.Hwnd)
            SendMessage(0xB, 1, 0, this.Hwnd)
            DllCall("InvalidateRect", "Ptr", this.Hwnd, "Ptr", 0, "Int", true)
        }
        result := KweetyRich.FromRuns(runs)
        result.Rtf := this.StreamOut()
        return result
    }

    PasteFormatted() {
        html := KweetyWindowsClipboard.ReadFormat("HTML Format", "UTF-8")
        runs := html != "" ? KweetyRich.HtmlRuns(html) : []
        hasRtf := html = "" && KweetyWindowsClipboard.ReadFormat("Rich Text Format") != ""
        if !hasRtf && (url := KweetyRich.LinkUrl(Trim(A_Clipboard, " `t`r`n"))) != "" {
            ; A copied URL can be a label for a different URL in the HTML clipboard.
            for run in runs
                if run.Url != "" {
                    url := ""
                    break
                }
            if url != "" && (runs.Length = 0 || KweetyRich.FromRuns(runs).Text = url) {
                this.InsertLink(url, url)
                return true
            }
        }
        if html != "" {
            this.StreamIn(KweetyRich.FromRuns(runs).Rtf, true)
            this.Focus()
            return true
        }
        SendMessage(0x302, 0, 0, this.Hwnd) ; Native RTF/plain paste.
        this.Focus()
        return hasRtf
    }

    LinkContext() {
        selection := this.Selection()
        text := this.GetPlain(4), pos := selection.Start + 1
        try {
            while (pos := InStr(text, 'HYPERLINK "', false, -pos)) {
                link := this.ReadLinkAt(text, pos - 1)
                if link && link.Url != "" && selection.End <= link.End && selection.Start < link.End {
                    link.Label := StrReplace(SubStr(text, link.LabelStart + 1, link.End - link.LabelStart), "`r", "`n")
                    return link
                }
                if pos = 1
                    break
                pos -= 1
            }
        } finally this.Select(selection.Start, selection.End)
        label := StrReplace(this.GetPlain(10), "`r", "`n") ; GT_SELECTION | GT_NOHIDDENTEXT
        return {Start: selection.Start, End: selection.End, Label: label, Url: KweetyRich.LinkUrl(label)}
    }

    InsertLink(url, label := unset) {
        if !IsSet(label)
            label := StrReplace(this.GetPlain(10), "`r", "`n")
        if label = ""
            label := url
        cf := this.SelectionFormat()
        effects := NumGet(cf, 8, "UInt")
        item := KweetyRich.FromRuns([{Text: label, Url: url, Color: "0563C1",
            Bold: !!(effects & 1), Italic: !!(effects & 2), Underline: true}])
        this.StreamIn(item.Rtf, true)
        this.Focus()
    }
}
