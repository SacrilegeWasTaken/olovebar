# Feature

Use to add or intentionally change behavior. Record delegated work under
`.planning/<task-key>/feature/`.

1. Establish how the user reaches the feature, what they observe, and the
   existing config, permission, and system-service behavior it must preserve.
   Use the [investigator](../../roles/investigator.md) if ownership or behavior
   crosses widgets, windows, or system boundaries.
2. Plan observable acceptance criteria and assign stable IDs. The
   [implementer](../../roles/implementer.md) owns the scoped change and extends
   the existing widget, model, or window entry point. Include a config migration
   only when the requested behavior requires one.
3. Use the [reviewer](../../roles/reviewer.md) for compatibility or lifecycle
   risk. The [validator](../../roles/validator.md) checks the normal and
   applicable fallback paths by criterion, exercising visible behavior in the
   bundled app.
