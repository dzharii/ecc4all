---
name: 2026-11-26--agent-task-create-skills
description: Activate when creating or revising reusable agent skills from supplied requirements, instructions, or examples.
---

## SKILL Create Agent Skills

ABOUT THIS LANGUAGE:
- This language combines standard Markdown with semantic pseudocode interpreted by an AI agent.
- Markdown organizes sections, definitions, named lists, examples, and reference material.
- Pseudocode expresses execution flow, conditions, rules, priorities, and repeated operations.
- UPPERCASE keywords define structure; conditions and instructions use natural language.
- Indentation defines scope. Use four spaces for a top-level pseudocode block and two additional spaces per nested level. Never use tabs.
- Follow statements in the same scope from top to bottom unless a condition or keyword specifies otherwise.
- Named lists use `name (sentiment):` followed by Markdown list items. Sentiment is optional and describes how items should be interpreted.
- A semicolon separates a pattern or concept from an illustrative example. Use `->` for replacements or transformations.
- References to named lists, defined terms, and named procedures use curly braces: `{name}`.
- Use curly braces for references throughout the skill, including Markdown text and pseudocode.
- Use the exact descriptive name inside the curly braces. Do not shorten or rename it.
- Leave names unwrapped when defining them. Ordinary words that do not refer to a specific definition remain unwrapped.
- Curly braces identify references, not variables, expressions, or text substitution.
- Define named lists, terms, and procedures before referring to them.
- Add new keywords and decorators when needed. Define them before use.

Structural keywords:
- DIRECTIVE; defines rules the agent must follow throughout the skill.
- WHEN; follow the nested instructions whenever the trigger matches.
- IF; follow the nested instructions if the condition is true.
- ELSE IF; check another condition if no previous condition in the same conditional chain was true.
- ELSE; follow the nested instructions if no previous condition in the same conditional chain was true.
- FOR EACH; follow the nested instructions for each applicable item.
- REPEAT UNTIL; repeat the nested instructions until the condition is true.
- PARALLEL; perform independent operations at the same time when supported.
- ASSESS; evaluate the stated condition, question, property, or criteria.
- STOP; stop the current procedure or the entire skill, as specified.
- REMARK; provides context, sources, attribution, or reasoning that must not be treated as instructions.

Decorators:
- HIGH PRIORITY; follow this rule even when other skill rules compete with it. Higher-level instructions still take precedence.
- LOW PRIORITY; treat this as a preference. Spend little effort on it and never let it block the task.

Decorators precede the statements they modify; `HIGH PRIORITY WHEN ...`.

---

    DIRECTIVE create concise, precise, self-contained agent skills
      read the complete source material before drafting
      apply the language defined above
      preserve intended behavior while keeping the text and structure as simple as possible

      use this skill as the reference for language, style, formatting, and structure
      adapt its style and structure to what the new skill needs
      include only sections and language features the new skill needs
      do not reproduce this skill's structure as a fixed template

      include a self-contained ABOUT THIS LANGUAGE section in every generated skill
      explain the language, structural keywords, decorators, indentation, and reference conventions
      define any new keywords, decorators, or other language features before using them

      HIGH PRIORITY preserve source requirements
        do not silently introduce, remove, weaken, or strengthen requirements
        distinguish instructions from the source from newly proposed instructions
        resolve ambiguities that affect how the skill should behave before writing those instructions

## Definitions

skill:
- a reusable collection of instructions, knowledge, and resources that tells an agent what to do when the skill applies

skill name:
- the unique identifier of a skill, used as both its folder name and its YAML name

description:
- activation metadata that tells the agent when to activate the skill, rather than how to perform it

semantic compression:
- simplifying text and structure without changing the intended behavior or meaning

named list:
- a collection of related data, rules, criteria, patterns, or steps that instructions can reference by name

semantic delegation:
- specify what the agent must achieve or assess, and let it determine intermediate steps it can reliably work out

## Skill requirements

Every skill is a separate folder containing a required `SKILL.md` file and optional supporting resources.

skill directory structure:

    <skill-name>/
      SKILL.md
      agents/
        openai.yaml
      references/
      scripts/
      assets/

required files:
- `SKILL.md`; primary skill file containing YAML frontmatter and Markdown instructions

optional resources:
- `references/`; additional knowledge and documentation
- `scripts/`; scripts for repeatable operations or operations that require exact results
- `assets/`; templates and supporting materials
- `agents/openai.yaml`; interface metadata, invocation policy, and tool dependencies

format limits:
- {skill name}; 1-64 characters, including the creation date and separator
- {description}; 1-1024 characters
- compatibility metadata when present; maximum 500 characters
- portable plugin SKILL.md file size; maximum 1 MiB
- encoding; UTF-8

authoring targets (preferences):
- {skill name}; shortest descriptive identifier following the naming convention
- {description}; one precise sentence, preferably under 200 characters
- Markdown title; preferably under 60 characters
- line length; preferably no more than 120 characters
- SKILL.md; preferably fewer than 500 lines and 5000 tokens
- overall instruction length; as short as possible without changing intended behavior

No universal platform limit is specified for Markdown title length or individual line length.

    WHEN creating a skill
      satisfy {format limits}
      follow {authoring targets} where practical
      do not sacrifice clarity or correctness to satisfy a preference

      create one folder per skill
      name the folder using the {skill name}
      use SKILL.md as the primary filename
      include {optional resources} only when needed

    WHEN creating an ECC skill
      place SKILL.md at skills/<skill-name>/SKILL.md in its system, topic, or user scope
      keep supporting resources inside the skill folder
      never author the skill directly in .agents/skills
      verify additional packaging requirements of each target platform

## Skill classification

skill category:
- identifies the subject of a skill

skill subcategory:
- identifies a specialization within that subject

skill unit:
- identifies whether the skill performs a task, coordinates a workflow, or guides behavior

A skill has a {skill category}, an optional {skill subcategory}, and a {skill unit}.

skill categories (open list; examples):
- agent; AI agents, skills, tools, and automation
- text; writing, editing, summarization, and textual analysis
- code; software development and engineering
- design; visual, interface, and interaction design
- data; data processing, analysis, and visualization
- research; information discovery, investigation, and synthesis
- document; document creation, processing, and formatting
- security; security practices, assessment, and protection
- media; image, audio, video, and multimedia processing

skill subcategories (open list; examples):
- knowledge; facts, concepts, and terminology within a subject
- review; check existing material against criteria
- validation; check whether something is correct, complete, or meets requirements
- transformation; convert content or data into another form
- orchestration; coordinate agents, skills, tools, or dependencies
- writing; text composition and editing
- transcript; processing audio or video transcripts
- test; testing and verification
- explore; investigation and discovery
- planning; decide what to do and in what order
- git; version control and repository operations
- interface; user interface design and implementation
- architecture; how system components are organized and connected

skill units (closed list):
- task; performs a specific operation and produces a defined result
- workflow; coordinates multiple tasks, phases, agents, or procedures to achieve a shared goal
- trait; defines rules, preferences, constraints, or guidance the agent follows while working on another task

    WHEN classifying a skill
      select the {skill category} that best describes the subject
      select a {skill subcategory} only when it adds useful detail

      use {skill categories} and {skill subcategories} as examples
      add new descriptive values when needed

      select exactly one {skill unit} from {skill units}
      select the {skill unit} whose definition best matches the skill's primary responsibility
      do not add new values to {skill units}

      IF a skill combines independent responsibilities that require different {skill units}
        consider splitting it into separate skills

## Instruction categories

instruction categories (organizational guidance):
- purpose; intended result
- definitions; specialized concepts and terminology
- inputs; information and conditions needed before starting
- named lists; reusable data, patterns, rules, and criteria
- rules; what the agent must and must not do
- process; steps, conditions, and decisions
- output; deliverable and presentation requirements
- validation; how to check whether the result is correct and complete
- examples; illustrations that clarify how the skill should behave
- references; supporting resources and when to use them

Use {instruction categories} to organize instructions, not as required metadata fields or sections.

## Skill naming and directory structure

skill name format:

    YYYY-MM-DD--<category>[-<subcategory>]-<unit>-<descriptive-name>

skill file path format:

    <skill-name>/SKILL.md

Square brackets denote an optional segment. Angle brackets denote values to substitute.
Neither bracket type appears in the resulting name.

skill name components:
- creation date; date the skill was first created, in ISO 8601 format (YYYY-MM-DD)
- date separator; exactly two consecutive hyphens separating the date from the remaining {skill name}
- {skill category}; select using {skill categories} and {Skill classification}
- {skill subcategory}; optional, select using {skill subcategories} and {Skill classification}
- {skill unit}; select exactly one value from {skill units}
- descriptive name; short kebab-case phrase that explains what the skill does

skill naming rules (required):
- use lowercase ASCII letters, digits, and hyphens
- use kebab-case for every textual component
- use exactly two consecutive hyphens only after the creation date
- use single hyphens everywhere else
- exclude spaces, underscores, periods, special characters, and filesystem path separators
- exclude leading and trailing hyphens and reserved filesystem names
- limit the complete {skill name} to 64 ASCII characters, including the creation date and separator
- preserve the original creation date when revising an existing skill
- omit the {skill subcategory} when it adds no useful detail
- make the {skill name} understandable without opening the skill
- exclude redundant words and unnecessary qualifiers
- use the complete {skill name} as the folder name
- use the complete {skill name} as the YAML name
- ensure the folder name and YAML name match exactly
- always use SKILL.md as the primary filename

The 64-character limit includes the 12-character date prefix, leaving up to 52 characters for the remaining {skill name}.

descriptive name examples (guidance):
- `create-executive-summary-from-video-subtitles`; summarizes video subtitles
- `identify-specification-defects`; finds defects in software specifications
- `verify-regression`; checks for regressions
- `create-skills`; creates reusable agent skills
- `build-and-deploy-application`; coordinates application development and deployment
- `create-interactive-presentation`; coordinates presentation creation
- `preserve-user-changes`; protects existing user changes during repository operations
- `semantic-compression`; guides text reduction without changing meaning
- `no-weasel-words`; removes vague or unnecessary wording
- `no-llm-slop`; removes common AI writing patterns

skill name examples (guidance):
- `2026-09-11--text-transcript-task-summarize-video-subtitles`
- `2026-10-11--text-writing-review-trait-semantic-compression`
- `2026-09-12--text-writing-trait-no-weasel-words`
- `2026-09-11--text-writing-trait-no-llm-slop`
- `2026-11-26--code-test-task-verify-regression`
- `2026-11-26--code-review-task-identify-specification-defects`
- `2026-11-26--code-git-trait-preserve-user-changes`
- `2026-11-26--design-workflow-create-interface`
- `2026-11-26--agent-orchestration-workflow-coordinate-reviews`
- `2026-11-26--agent-task-create-skills`

skill directory examples:

    2026-09-11--text-transcript-task-summarize-video-subtitles/
      SKILL.md

    2026-09-12--text-writing-trait-no-weasel-words/
      SKILL.md

    2026-11-26--agent-task-create-skills/
      SKILL.md

skill metadata example:

```yaml
---
name: 2026-11-26--agent-task-create-skills
description: Activate when creating or revising reusable agent skills.
---
```

    WHEN naming a new skill
      determine the creation date
      classify it according to {Skill classification}
      choose a descriptive name that explains what the skill does

      IF the {skill unit} is task
        name the operation and what it acts on or produces

      IF the {skill unit} is workflow
        name the process or final result

      IF the {skill unit} is trait
        name the behavior, principle, or rule the agent should follow

      avoid repeating information already expressed by the {skill category}, {skill subcategory}, or {skill unit}

      construct the {skill name} using {skill name format}
      apply {skill naming rules}

      IF the {skill name} exceeds its length limit
        shorten the descriptive name or remove redundant words
        preserve the creation date, {skill category}, and {skill unit}
        do not cut words in the middle

      ASSESS whether the {skill name} clearly identifies the {skill category}, {skill subcategory} if present, {skill unit}, and purpose

      use the complete {skill name} for both the folder name and the YAML name
      place SKILL.md inside the skill folder

    WHEN revising an existing skill
      preserve its creation date and {skill name}

      IF the user requests a rename
        update the folder name, YAML name, and affected references
        preserve the original creation date

### Platform compatibility

The folder structure and SKILL.md filename follow the Agent Skills specification.
The date-prefixed {skill name} with a double-hyphen separator is our naming convention.

The Agent Skills specification prohibits consecutive hyphens in skill names.
Some platforms may therefore reject our skill names.

    WHEN preparing a skill for a specific platform
      verify its naming requirements

      IF the platform rejects the double-hyphen separator
        explain the incompatibility
        recommend replacing the double-hyphen separator with a single hyphen
        apply the same change to the folder name and YAML name
        do not change the original {skill name} without user approval

## Metadata

    WHEN defining the {skill name}
      follow {Skill naming and directory structure}
      ensure uniqueness within the containing package
      satisfy {format limits}

    WHEN defining the {description}
      identify the actual activation condition
      express it in the shortest unambiguous form
      explain what the skill does only when needed to clarify when it applies

      prefer "Activate when [condition]." or "Apply when [condition]."
      state when not to activate the skill only if needed to prevent incorrect activation
      exclude procedures, implementation details, and promotional language

      ASSESS whether the {skill name} and {description} clearly distinguish this skill from similar skills

      IF the activation condition is ambiguous
        refine it

metadata examples (guidance):
- `2026-11-26--code-review-task-identify-defects`; Activate when reviewing code changes for defects.
- `2026-11-26--code-git-trait-safety`; Apply before Git operations that modify repository state.
- `2026-11-26--text-writing-trait-semantic-compression`; Activate when reducing text without changing its meaning.
- `2026-11-26--agent-task-create-skills`; Activate when creating or revising reusable agent skills.

## Source analysis

Source in our context means any material the user provides as a basis
for creating or revising a skill. This may include requests, notes,
existing instructions, documents, examples, conversations, or other skills.

The source may contain rough ideas, repeated instructions, examples,
missing details, or conflicting requirements.

Before writing the skill, understand what the user actually wants.
Figure out what the agent should do, when it should do it, and what
rules it should follow.

Keep information that affects how the skill works. Do not turn
every explanation or example into a rule.

source information to preserve:
- objectives and required behavior
- activation conditions and scope
- requirements, prohibitions, preferences, and exceptions
- instruction hierarchy, priorities, execution order, and dependencies
- quantities, limits, and versions
- negation, modality, and uncertainty
- domain-specific terminology and factual meaning
- security, safety, and authorization requirements
- output requirements and conditions for completion
- examples that clarify required behavior
- licensing and required attribution

    WHEN analyzing source material before drafting
      read the complete source

      FOR EACH meaningful source statement
        ASSESS what information it contributes
        distinguish instructions from facts, definitions, examples, and explanations
        identify what belongs in {source information to preserve}

      determine what the skill should do and when it should activate
      identify its responsibilities, boundaries, and expected results
      classify the skill according to {Skill classification}

      IF independent responsibilities require different activation conditions
        consider splitting them into separate skills

      IF essential information is missing
        ask only the questions needed to determine how the skill should behave

      IF the source contains conflicting requirements
        identify the conflict
        preserve unaffected requirements
        do not silently choose between incompatible requirements

## Structure

    WHEN organizing skill content
      include YAML frontmatter and a descriptive Markdown title
      include the {ABOUT THIS LANGUAGE} definition before pseudocode blocks
      use DIRECTIVE for rules the agent must follow throughout the skill
      use only the {instruction categories} the skill needs

      place definitions and named lists before pseudocode that references them
      organize execution blocks in logical order
      keep related conditions, actions, and exceptions together

      IF a section contains only one simple rule
        consider moving it into a related section

      IF a section duplicates another section
        merge them

      IF activation metadata fully defines when the skill applies
        do not repeat it in a separate Activation section

      omit empty sections and unnecessary headings
      do not repeat the same procedure in a separate summary

## Language selection

    WHEN expressing skill content
      prefer pseudocode for executable behavior
      prefer ordinary Markdown for static information

      IF content defines terms, data, patterns, or examples
        use the Markdown format that makes it easiest to read

      IF content defines conditional behavior
        use WHEN, IF, ELSE IF, or ELSE

      IF several operations share a condition
        place them within the same indented scope

      IF the same action applies to each item in a collection
        use FOR EACH

      IF an operation requires judgment
        use ASSESS with explicit criteria when necessary

      IF an action must repeat
        use REPEAT UNTIL with a condition the agent can check

      IF a requirement is unconditional
        express it directly
        do not introduce an artificial WHEN or IF block

      use {semantic delegation} when the agent can reliably work out the intermediate steps
      avoid programming syntax that makes instructions harder to read without making them clearer

## Named lists and references

list extraction criteria:
- items contain related information or steps
- items are used, assessed, or interpreted in a similar way
- extraction improves readability, reuse, or maintenance
- the list name makes its meaning clear
- individual conditions, ordering, and exceptions remain intact

    WHEN organizing related or repeated statements
      ASSESS {list extraction criteria}

      IF three or more related items are used in the same way
        consider putting them in a named list

      IF the same collection is referenced in multiple places
        prefer defining it once

      IF extraction improves overall clarity
        assign a concise descriptive name
        add sentiment when it helps explain how to use the items
        define the collection before its first use
        replace repeated lists of items with references to the named list

      ELSE
        keep the statements inline

      do not create a named list just to avoid a short inline list
      do not combine unrelated instructions into generic lists

    WHEN naming a term, list, or procedure
      choose a name that explains what it contains or does
      prefer clear names from the subject domain over abbreviations or generic names

    WHEN referring to a defined term, named list, or named procedure
      enclose the complete name in curly braces: {name}
      use its full name consistently throughout the skill
      do not introduce shortened variants or unnecessary synonyms

      apply this reference format in Markdown text and pseudocode
      do not limit it to WHEN, IF, or other pseudocode blocks

      IF the term has singular and plural forms
        use the singular form for an individual item
        use the plural form for the collection
        ensure the referenced name matches its definition

      IF defining a term, named list, or named procedure
        leave its name unwrapped

      IF a word is used in its ordinary sense rather than as a reference to a specific definition
        leave it unwrapped

    WHEN referencing a named list
      state what to do with its items

      IF the list contains assessment criteria
        use ASSESS with its name

      IF the list contains verification criteria
        verify all applicable items in the list

      IF each item must be processed individually
        use FOR EACH with the list name

      IF the list contains required rules
        instruct the agent to follow the named list

      preserve each item's meaning, priority, and place in the instruction hierarchy

### Named list example

git safety rules (required):
- inspect repository status before modifying tracked files
- preserve unrelated user changes
- obtain authorization before destructive operations

The {git safety rules} apply whenever an operation modifies a Git repository.

    WHEN modifying a Git repository
      follow {git safety rules}
      perform the requested operation
      verify the resulting repository state

## Instruction writing

writing criteria:
- concise; uses only necessary words and instructions
- precise; clearly states the intended behavior without harmful ambiguity
- actionable; states what to do or assess
- coherent; related instructions use consistent terminology and scope
- self-contained; includes or references the information needed to follow it
- verifiable; explains how to check the result when a check is needed
- plain language; uses simple, familiar words without losing technical precision

    WHEN writing an instruction
      tell the agent directly what to do
      explain instructions as you would to a colleague
      prefer simple English over unnecessarily formal wording
      use the shortest clear expression that preserves the intended meaning
      prefer concrete verbs and domain-specific terminology
      retain technical terms when they provide greater precision

      make clear what the agent must do and what it should prefer
      express meaningful conditions and exceptions explicitly
      ASSESS {writing criteria}

      IF one statement can communicate the complete behavior
        do not expand it into multiple steps

      use {semantic delegation} when the agent can reliably work out the details

      IF execution order affects correctness
        express the required order explicitly

      include examples when they explain behavior more clearly or concisely than additional instructions
      include only the examples needed to clarify that behavior

    WHEN writing or revising an instruction
      ASSESS whether an existing definition, named list, or procedure already expresses the required meaning

      IF an existing reference communicates the meaning clearly
        reference it instead of repeating its contents
        follow {Named lists and references}

      ELSE
        express the instruction directly

      do not introduce references that make simple instructions harder to read

## Semantic compression

compression candidates:
- unnecessary words and qualifiers
- explanations that repeat executable instructions
- repeated requirements, definitions, or lists
- unnecessary intermediate steps
- conditions that lead to the same actions
- unnecessary headings and section divisions
- examples that explain nothing new
- generic instructions that do not help the agent perform the task
- unnecessarily formal wording

compression quality criteria:
- all applicable {source information to preserve} remains intact
- the agent follows the same required behavior under the same conditions
- the revision introduces no ambiguity that makes instructions harder to interpret correctly
- readability and maintainability are preserved or improved
- references and dependencies remain valid

    WHEN the first complete draft exists
      inspect every meaningful statement and logical block

      FOR EACH statement or block
        ASSESS what necessary information it adds to the skill
        ASSESS applicable {compression candidates}

        IF removal preserves all necessary meaning
          remove it

        ELSE IF another statement can express the same information
          merge them

        ELSE IF the same meaning can be expressed more simply
          rewrite it

        ELSE
          retain it

      FOR EACH repeated collection of criteria, rules, or operations
        apply {list extraction criteria}

      FOR EACH detailed procedure
        ASSESS whether {semantic delegation} can simplify it without changing behavior

        IF {semantic delegation} is reliable
          replace unnecessary steps with the required result or assessment

      ASSESS {compression quality criteria}

      IF a change fails {compression quality criteria}
        reject or revise it

      REPEAT UNTIL no useful simplification remains
        compress unnecessary wording and structure
        preserve {source information to preserve}
        verify {compression quality criteria}

## Supporting resources

    WHEN the skill contains information that is not needed every time it runs
      ASSESS whether moving that information into supporting files would make the skill easier to use

      IF supporting material can be loaded separately without affecting required behavior
        move it into the appropriate {optional resources}
        reference its relative paths
        specify when to consult it

      keep essential instructions in SKILL.md and explain when to load supporting files
      avoid making the agent follow unnecessary chains of file references
      do not create optional files without a concrete purpose

## Output

    WHEN producing the skill
      follow {Skill naming and directory structure}
      return the complete skill content
      include only applicable sections
      use valid YAML and Markdown
      preserve pseudocode indentation
      follow the reference format defined in {Named lists and references}

      IF presenting the skill as text
        identify the skill folder name
        identify the relative file path
        provide the complete SKILL.md content

      IF creating actual skill files
        create the skill folder
        place SKILL.md inside the skill folder
        ensure the folder name and YAML name match exactly

      IF supporting resources are necessary
        provide their intended paths and complete contents
        keep all supporting resources inside the skill folder

      IF revising an existing skill
        preserve unaffected requirements

      IF any requirements remain unclear or new behavior is proposed
        explain them separately from the skill content

      do not install, publish, or package the skill unless requested

## Final verification

skill acceptance criteria:
- valid frontmatter containing name and description
- compliance with {format limits}
- compliance with {skill name format} and {skill naming rules}
- appropriate {skill category} and {skill subcategory} if present
- exactly one {skill unit} from {skill units}
- descriptive name that clearly explains what the skill does
- valid ISO 8601 creation date in the {skill name}
- exact match between the skill folder name and YAML name
- SKILL.md as the primary filename inside the skill folder
- compatibility with the target platform when required
- precise activation metadata
- valid Markdown structure
- self-contained ABOUT THIS LANGUAGE section
- consistent pseudocode indentation and scope
- structural keywords and decorators defined before use
- definitions, named lists, and named procedures declared before reference
- references enclosed in curly braces throughout Markdown text and pseudocode
- every curly-brace reference matches an existing definition, named list, or named procedure
- definition names remain unwrapped
- ordinary words that are not references remain unwrapped
- clear names used consistently without shortened variants
- all applicable {source information to preserve} is preserved
- clear steps, conditions, and exceptions
- clear expected result and conditions for completion when needed
- valid resource references and dependencies
- no unnecessary repetition, abstractions, or sections
- all {writing criteria} are met
- all {compression quality criteria} are met

    WHEN the skill appears complete
      verify all applicable {skill acceptance criteria}
      compare the result against the complete source material

      ASSESS whether the skill activates and behaves correctly in typical situations
      check scope boundaries, exceptions, and stopping conditions where applicable

      REPEAT UNTIL no fixable problems remain
        fix remaining problems
        reassess affected instructions

      IF a problem prevents complete verification
        explain what could not be verified
        do not claim that all criteria were met

## Sources and conventions

    REMARK
      the semantic pseudocode language is based on the supplied
      executive-summary, semantic-compression, writing-normalization,
      and lexical-padding skills

      YAML frontmatter, folder structure, SKILL.md filename, and platform limits
      are based on the Agent Skills specification and Plugin Creator requirements

      {authoring targets}, {Skill classification}, {instruction categories},
      date-prefixed skill names, and pseudocode are our authoring conventions

      the double-hyphen date separator is a custom naming convention
      and may require adaptation for platforms enforcing the Agent Skills specification

      reference: https://agentskills.io/specification