# Contributing

Thanks for helping. Mesh aims to stay small, native and low on resources. Please keep that in mind.

- **Build:** `./build.sh --native`, then open `build/Mesh.app`.
- **No dependencies.** Use only Apple frameworks: no package managers, no bundled web engines.
- **Messenger page changes:** if a feature broke because messenger.com changed, prefer ARIA roles, `href` patterns or page structure in `Sources/Scripts.swift` over generated class names like `x9f619`.
- **Privacy:** don't add analytics, crash reporting or any network request that isn't to messenger.com.
- Keep pull requests focused, and describe how you tested them.
