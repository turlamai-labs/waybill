# Waybill maintainer contract

## Scope

Waybill is standalone, GUI-neutral software distribution infrastructure
for Racket. Read [docs/architecture.md](docs/architecture.md) for the
accepted library and CLI scope and the boundary of the initial transfer slice. Use `{skills_root}/tlai-product/SKILL.md`
for family workflow guidance and the [repository layout standard](https://github.com/turlamai-labs/turlamai.github.io/blob/master/docs/REPOSITORY-LAYOUT-STANDARD.md)
for package structure.

Keep Rivet, Glaze, and GUI dependencies out of Waybill. Frameworks own
application compilation, runtime staging, and UI. Products own release and
rollout policy, update UX, trust configuration, credentials, and platform
identity. The architecture defines which distribution primitives can move
into Waybill. In the initial transfer API, callers authenticate metadata
and supply their artifact-signature policy before final file placement.

## Validation and handoff

- Use `waybill/` for the library, `waybill-doc/` for Scribble and
  `waybill-test/` for tests. Prefix test modules with `waybill-`.
- Run `raco test -p waybill` and
  `raco setup --doc-index --check-pkg-deps --pkgs waybill` from a linked
  install. Keep the Linux, macOS and Windows CI matrix green.
- Update Scribble, paired English and Chinese READMEs, and the changelog
  when behavior or public usage changes.
- Record cross-repository implementation and validation in issues. Link
  [Rivet #506](https://github.com/turlamai-labs/rivet/issues/506) when changing
  the recorded ownership boundary. Keep package publication separate
  from source integration and downstream release qualification.
