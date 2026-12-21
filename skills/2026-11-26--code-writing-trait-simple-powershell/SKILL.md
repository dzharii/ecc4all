---
name: 2026-11-26--code-writing-trait-simple-powershell
description: >-
  Apply when writing or revising PowerShell, especially in ECC, to favor
  simple, readable constructs close to constrained-language syntax.
---

# Simple PowerShell Style

## Skill dependencies

None.

ABOUT THIS LANGUAGE:
- This language combines Markdown headings, plain instructions, and semantic pseudocode interpreted by an AI agent.
- DIRECTIVE defines a rule followed throughout the skill.
- WHEN states when the nested instructions apply.
- IF and ELSE state conditional behavior.
- FOR EACH applies the nested instructions to every relevant item.
- ASSESS means check the named criteria and act on the result.
- HIGH PRIORITY marks a rule that wins over preferences in this skill.
- LOW PRIORITY marks a preference that must not block required behavior.
- Indentation defines scope. Use spaces, not tabs.
- Names in curly braces refer to a named list, term, or procedure defined earlier.

## Definitions

simple PowerShell style:
- direct PowerShell syntax that is easy to read and change
- ordinary parameters, functions, conditionals, loops, hashtables, and arrays
- close to constrained-language-friendly syntax without pretending that every valid
  ECC requirement is constrained-language compatible

required advanced construct:
- a construct that is necessary for correctness, security, interoperability, or a specific API
- a simpler readable form would not provide the same result

## Simple PowerShell rules

simple PowerShell rules (required):
- Prefer `{simple PowerShell style}` unless a `{required advanced construct}` is justified.
- Do not add `$script:` for local or normal function state. Use it only for
  deliberate module-wide mutable state that callers cannot manage more simply.
- Use an ordinary hashtable unless key order is observable and required. Add
  `[ordered]` only for that case.
- Do not add `[pscustomobject]` by default. Return an ordinary hashtable when a
  mapping is sufficient; use an explicit object only when a structured
  pipeline contract requires it.
- Do not add `[CmdletBinding()]` by default. Add it only when advanced-function
  behavior is needed, such as `ShouldProcess`, common parameters, or pipeline
  parameter binding.
- Use normal arrays and loops. Add `@(...)` or an array cast only when a
  pipeline result must have guaranteed array shape.
- Prefer `-eq`, `-ieq`, `-ne`, and `-ine` for readable comparisons. Use
  `[string]::Equals(...)` only when exact ordinal or culture behavior matters.
- HIGH PRIORITY never use a backtick for PowerShell line continuation. Backticks are whitespace-sensitive and brittle.
- Prefer one readable line for a short command. For a long command with many
  parameters, create a parameter hashtable and use splatting.
- Keep .NET classes, reflection, dynamic invocation, and complicated type syntax
  for cases where normal PowerShell commands cannot provide the needed behavior.
- Preserve existing behavior and established ECC safety requirements. Correctness wins over a style preference.

## Apply the style

    DIRECTIVE apply when writing or revising PowerShell
      follow {simple PowerShell rules}

      FOR EACH proposed advanced or verbose construct
        ASSESS whether it is a {required advanced construct}

        IF it is a {required advanced construct}
          retain only the smallest syntax needed

        ELSE
          replace it with a simpler form from {simple PowerShell style}

      run the relevant PowerShell parser and focused tests
      inspect the result for hidden whitespace sensitivity, unnecessary casts, and repeated module-scope state

## Examples

### Normal functions

Bad:

```powershell
function Get-EccExample {
    [CmdletBinding()]
    param(
        [string] $Name
    )
}
```

Good:

```powershell
function Get-EccExample {
    param(
        [string] $Name,
        [switch] $Required
    )
}
```

Prefer the explicit function body. Add `[CmdletBinding()]` only when its behavior is needed.

### Mappings and objects

Bad by default:

```powershell
$record = [pscustomobject][ordered]@{
    Name = $Name
    Path = $Path
}
```

Good:

```powershell
$record = @{
    Name = $Name
    Path = $Path
}
```

Keep a structured object only when callers rely on object properties or serialization that a hashtable does not provide.

### Scope

Bad:

```powershell
$script:temporaryResult = $result
```

Good:

```powershell
$temporaryResult = $result
```

Use `$script:` only for intentional state shared across module functions.

### Comparisons

Good default:

```powershell
if ($entry.Key -ieq $Key) {
}
```

Use an explicit comparison only when needed:

```powershell
if ([string]::Equals($entry.Key, $Key, [StringComparison]::Ordinal)) {
}
```

### Long commands

Bad:

```powershell
Assert-EccSettingValue `
    -Key $record.CanonicalKey `
    -Definition $record.Definition `
    -Value $entry.Value
```

Good:

```powershell
$arguments = @{
    Key = $record.CanonicalKey
    Definition = $record.Definition
    Value = $entry.Value
}
Assert-EccSettingValue @arguments
```

For a short call, keep one line:

```powershell
Assert-EccSettingValue -Key $key -Value $value
```

## Completion

    WHEN the PowerShell change appears complete
      verify {simple PowerShell rules} are followed
      confirm every retained advanced construct is a {required advanced construct}
      confirm no backtick is used for line continuation
      run the smallest relevant parser and test command
