# PRBar — Plan 26: respuestas del autor y respuestas retenidas

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.
> Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** que un PR que revisé vuelva a Updated Since My Review cuando el autor contesta (aunque no haya commit), con el
motivo a la vista, y que Claude juzgue esas respuestas en la re-review; y que Respond nunca publique una respuesta que
dice un fix que no se hizo (la retiene, explica por qué —también si fue la configuración de permisos de Claude Code— y
deja publicarla a mano).

**Spec:** `docs/superpowers/specs/2026-12-09-prbar-author-replies-design.md` (AR.1–AR.6, HR.1–HR.3).

**Architecture:** todo lo nuevo es derivado y opcional. `ReviewUpdateReason` (Wire) sale de `ActionClassifier` con los
datos que ya trae el refresh; `ClassifiedPR.updateReason` lo calcula. `PRInfo.updateReason`, `ReviewInfo.updateReason`,
`RespondItemInfo.heldReason` y `RespondInfo.heldReplies` son opcionales (sin versión de protocolo nueva).
`ReviewMemory` suma `authorReplies`; `PreviousStatus` suma `answeredValid`. `RespondHeldReplies` decide qué respuesta
se retiene a partir del registro (nada se guarda); `RespondPublisher.postReplies` y `RespondCounts.pendingReplies` lo
usan. `RespondQueue.postHeldReply` publica una retenida. `ClaudeStreamParser` emite `.permissionDenied` y
`FixImplementer` lo convierte en el resumen del fix.

**Tech Stack:** Swift 6 / SwiftPM (solo Command Line Tools), SwiftUI, swift-argument-parser, runner propio
(`PRBarTests`); web: Preact + TypeScript + Vitest.

---

## Convenciones

- Worktree `PRBar-wt-replies`, rama `feat/author-replies`. Commits chicos en inglés, sin atribuciones. No pushear.
- Builds solo debug, de a uno: `swift build --product PRBar`, `swift build --product PRBarCLI`,
  `swift build --product PRBarTests`. Tests: `swift run PRBarTests "<filtro>"`; la suite completa al final.
- Web: `cd web && npm test` (Vitest) y `npx tsc --noEmit`.
- TDD: el test primero, verlo fallar, implementar, verlo pasar, commit.

## Task 1: `ReviewUpdateReason` y el clasificador (AR.1–AR.3)

- [ ] Tests en `ClassifierTests`: comentario general del autor después de mi review → `.updatedSinceMyReview` y
  `authorReplied`; respuesta en hilo (review `COMMENTED` del autor) → igual; review propia del autor → igual; bot que
  comenta → `.other`; mi comentario → `.other`; commit + respuesta → `both`; solo commit → `newCommits`; respuesta
  anterior a mi review → `.other`; aprobado + respuesta → `.other`.
- [ ] `ReviewUpdateReason` en `PRBarWire` (`title`), `ActionClassifier.reviewUpdateReason`, `classify` lo usa,
  `ClassifiedPR.updateReason`.
- [ ] Commit.

## Task 2: CLI, JSON y Mac (AR.4)

- [ ] `PRInfo.updateReason` (opcional) + test de decodificación de un `PRInfo` viejo; `ReviewInfo.updateReason`.
- [ ] `prbar prs` (Section con el motivo) y `prbar review show` (encabezado); tests de render.
- [ ] `UpdateReasonLabel` en `PRRowView` y `PRListRow` (+ VoiceOver).
- [ ] Commit.

## Task 3: web (AR.4)

- [ ] `PRInfo.updateReason` en `protocol/commands.ts`; `rowParts` muestra la línea de estado `replied` en Updated Since
  My Review; ícono y color en `PRRow`. Test en `models.test.ts` (con y sin el campo).
- [ ] Commit.

## Task 4: memoria de reviews (AR.5–AR.6)

- [ ] Tests: `ReviewMemory.build(…, prAuthor:)` junta comentarios generales y cuerpos de review del autor posteriores a
  la última review (sin bots, sin vacíos, sin anteriores); `previous-reviews.md` los muestra neutralizados entre
  marcadores; `RecommendedAction` con `answeredValid` (cuenta como fixed; motivo "answered"); `previousHeader`;
  `previousSummary`; decodificación de `answeredValid` y de un valor desconocido.
- [ ] `PreviousStatus.answeredValid`, schema, prompt de la etapa 1, `ReviewPipeline.memory` pasa el autor.
- [ ] Mac (`PreviousCommentsSection` color) y web (`STATUS_LABEL`, tipo, CSS).
- [ ] Commit.

## Task 5: respuestas retenidas (HR.1)

- [ ] Tests: `RespondHeldReplies.reason` (failed, noChanges, sin resultado, committed, sin texto, respuesta pura, ya
  publicada, CI); `pendingReplies` sin retenidas; `postReplies` publica la pura y la del fix commiteado y no la del
  fallido; con `result == nil` retiene las de fix.
- [ ] Implementación en `RespondModels`/`RespondPublisher`.
- [ ] Commit.

## Task 6: publicar una retenida (HR.2)

- [ ] Tests en `RespondQueueTests`: `postHeldReply` publica con el texto editado, guarda `posted` y la selección,
  actualiza `done`; falla si el ítem no está retenido o si hay un job.
- [ ] `AppCommand.respondPostReply(pr:item:text:confirmed:)` (Name, dispatcher, `CommandActions`, fakes, CLIRouter,
  `RemotePolicy` lo niega); `prbar respond post-reply`; `RespondInfo.heldReplies`, `RespondItemInfo.heldReason`; render
  (`held`, "Held: …"). Tests de parsing, dispatcher, render, JSON viejo.
- [ ] Ventana: nota en la revisión, tarjeta "Held Replies" en `done` (texto editable, Post Reply Anyway, Retry Fix).
- [ ] Notificación `.published(replies:pushed:held:)`; test.
- [ ] Commit.

## Task 7: permisos de Claude Code (HR.3)

- [ ] Tests en `ClaudeStreamTests`: `system/permission_denied`, `tool_result` con "Permission to read … has been
  denied" y "denied by your permission settings" (con el archivo del `tool_use`), `permission_denials` del `result`, sin
  duplicados; un error cualquiera no cuenta.
- [ ] Tests en `FixImplementerTests`: un fix `failed` con negaciones → resumen "Claude Code’s permission settings block
  .env.example".
- [ ] Commit.

## Task 8: cierre

- [ ] QA `docs/qa/plan-26-checklist.md`.
- [ ] Suite completa, tests web, builds de PRBar y PRBarCLI.
- [ ] Code review del diff de la rama; arreglar lo importante; suite completa otra vez.
