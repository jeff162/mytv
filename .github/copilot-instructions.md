# Project general coding guidelines

## Code Style

- Use semantic HTML5 elements (header, main, section, article, etc.)
- Prefer modern JavaScript (ES6+) features like const/let, arrow functions, and template literals

## Naming Conventions

- Use PascalCase for component names, interfaces, and type aliases
- Use camelCase for variables, functions, and methods
- Prefix private class members with underscore (_)
- Use ALL_CAPS for constants

## Code Quality

- Use meaningful variable and function names that clearly describe their purpose
- Include helpful comments for complex logic
- Add error handling for user inputs and API calls

## Agent Behavior

- Calibrate implementation rigor to risk: low-observability or hard-to-reverse changes require stronger verification before completion.
- Prefer shared components and established patterns over page-specific duplication.
- If implementation and documentation diverge, update docs or explicitly call out the mismatch.
- Do not perform git write actions (`git add`, `git commit`, `git push`, history rewrites) unless the user explicitly requests them.
- Prefer refactors that solve a concrete maintainability problem; do not split code into smaller pieces purely for the sake of decomposition.
