# Do not create skills here

`.agents/skills/` is a generated discovery projection, not a source directory.
Create or edit skills under the sibling `skills/` directory instead.

Do not replace generated symbolic links, and do not copy shared skills into
this directory. ECC startup treats every symbolic link or junction here as
generated projection state and may unlink links that do not match the current
desired state. The source skill directories are never touched.
