# Locates a choice in the pi selector dialog (ui.select / ui.confirm) at the bottom of a screen.
# Source this file. pi selectors only move with arrows or j/k, so the caller must send keys,
# never digits, and must reset the cursor first because its position is unknown.

# Usage: pi_dialog_choice TITLE CHOICE < screen
# TITLE is the first line of the dialog title as seen by the operator; whitespace is ignored
# because pi wraps long titles. CHOICE must equal exactly one option.
# Prints "INDEX COUNT" (INDEX is 0-based). Fails when the bottom of the screen is not a pi
# selector whose title starts with TITLE, or when CHOICE is missing or ambiguous.
pi_dialog_choice() {
  # Byte comparison: some locales make distinct Japanese strings compare equal in awk.
  LC_ALL=C awk -v title="$1" -v choice="$2" '
    function squash(s) { gsub(/[ \t]/, "", s); return s }
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function border(s) { s = trim(s); return s != "" && s ~ /^(─)+$/ }
    function die(msg) { print msg > "/dev/stderr"; failed = 1; exit 1 }
    { line[NR] = $0 }
    END {
      if (failed) exit 1
      hint = 0
      for (i = NR; i >= 1; i--) if (index(line[i], "↑↓ navigate")) { hint = i; break }
      if (!hint) die("no pi selector dialog on screen")
      # Only the footer may follow the dialog; an older dialog higher up is not current.
      rest = 0
      for (i = hint + 1; i <= NR; i++) if (trim(line[i]) != "") rest++
      if (rest > 12) die("pi selector dialog is not at the bottom of the screen")
      i = hint - 1
      while (i >= 1 && trim(line[i]) == "") i--
      if (line[i] ~ /^[ \t]*\([0-9]+\/[0-9]+\)[ \t]*$/) die("scrolling selector is not supported")
      count = 0
      while (i >= 1 && trim(line[i]) != "") {
        opt = trim(line[i])
        sub(/^→ /, "", opt)
        option[count++] = opt
        i--
      }
      if (count == 0) die("pi selector dialog has no options")
      text = ""
      for (; i >= 1 && !border(line[i]); i--) text = line[i] text
      if (i < 1) die("pi selector dialog has no top border")
      want = squash(title)
      if (want == "" || index(squash(text), want) != 1) die("current dialog does not have the expected title")
      found = -1
      for (k = 0; k < count; k++) {
        if (option[k] != choice) continue
        if (found >= 0) die("choice is ambiguous")
        found = k
      }
      if (found < 0) die("choice not in the current dialog")
      # Options were collected bottom-up.
      print count - 1 - found, count
    }'
}
