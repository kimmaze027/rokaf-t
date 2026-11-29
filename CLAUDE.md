# CLAUDE.md

This repository follows the HUBB1E agent configuration (hac).
Load `${HAC_DIR:-~/.hac}/AGENTS.md` and `${HAC_DIR:-~/.hac}/rules/CRITICAL.md`
before acting; they define branch strategy, security, and verification rules.

## Branch Rule

- Branch strategy: GitHub Flow
- Base branch: main

## Repository-Local Language Override

- Per explicit repository owner instruction, documentation (`README.md`, `docs/**`) and source code comments in this repository are written in Korean.
- Git commit messages, PR titles/bodies, and GitHub repository metadata remain in English.
