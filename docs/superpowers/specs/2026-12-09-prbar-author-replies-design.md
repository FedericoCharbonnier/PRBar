# PRBar — Respuestas del autor y respuestas retenidas (diseño)

**Estado:** aprobado (decisiones A y B del pedido; este documento no las vuelve a discutir).
**Motivo:** un caso real (un PR del equipo): (1) el reviewer comentó con dos pendientes en el cuerpo de su review, el
autor contestó con un comentario general sin commit nuevo y el PR **desapareció** de la lista del reviewer; (2) en el lado
del autor, un fix de Respond falló (la configuración de permisos de Claude Code no dejaba leer/editar `.env*`) y la
respuesta de ese comentario **se publicó igual** diciendo "ya lo agregué".

Los números (AR.x del lado del reviewer, HR.x del lado de Respond) son los que citan el plan 26, los tests y el QA.

---

## AR — Lado del reviewer: "el autor respondió"

### AR.1 Cuándo un PR va a Updated Since My Review

Un PR ajeno que revisé (mi última review no es `APPROVED`; las pendientes y descartadas no cuentan, como hoy) va a
**Updated Since My Review** si, después de esa review:

- hay un commit nuevo (`lastCommitAt > review.submittedAt`, como hoy), **o**
- el **autor del PR** escribió algo: un comentario general (pestaña Conversation), una respuesta en un hilo de review o
  una review propia con cuerpo o comentarios.

No cuentan los bots ni mis propios comentarios. Lo demás (draft → Other, review pedida → To Review, aprobado → Other)
no cambia.

### AR.2 Datos: sin consultas nuevas

La consulta del refresh (`Queries.openPullRequests`) ya trae `reviews(last: 50)` (autor, tipo, estado, fecha) y
`comments(last: 50)` (autor, tipo, fecha). En GitHub, responder en un hilo de review crea una review `COMMENTED` del que
responde, así que las respuestas del autor en hilos y sus reviews propias llegan como `PRReview` del autor con estado
`COMMENTED` (o `CHANGES_REQUESTED`/`APPROVED` en el raro caso de que el autor se lo ponga). Una review `COMMENTED` del
autor siempre tiene cuerpo o comentarios (GitHub no deja publicar una vacía). **No se agrega ningún campo a la consulta**
(el costo del refresh no cambia). Límite conocido: con más de 50 reviews o 50 comentarios en el PR, lo más viejo no se
ve; lo nuevo (lo que importa acá) siempre está.

### AR.3 Por qué está ahí: `ReviewUpdateReason`

`ReviewUpdateReason` (en `PRBarWire`): `newCommits`, `authorReplied`, `both`. `ActionClassifier.reviewUpdateReason(pr,
me:)` lo calcula (nil = el PR no está actualizado desde mi review); `classify` lo usa para decidir
`.updatedSinceMyReview`. `ClassifiedPR.updateReason` lo deriva (con `account` como "yo"), sin guardarlo: los
`state.json` viejos no cambian.

Textos (inglés, UI): `newCommits` → "New commits", `authorReplied` → "Author replied · no new commits", `both` → "New
commits · author replied".

### AR.4 Dónde se ve

- **Filas** (popover y ventana principal): debajo de repo/rama, una línea chica con `text.bubble` y el texto, **solo**
  para `authorReplied` y `both` (`newCommits` es lo de siempre y no suma línea). También en la etiqueta de VoiceOver.
- **CLI**: `prbar prs` muestra la razón en la columna Section ("Updated Since My Review (author replied)");
  `prbar review show` la agrega en el encabezado. `--json`: `PRInfo.updateReason` (opcional) y
  `ReviewInfo.updateReason` (opcional).
- **Web/iPhone**: la fila de la sección Updated Since My Review muestra "Author replied · no new commits" (o "New commits
  · author replied") como línea de estado. Campo opcional en `PRInfo`: sin cambio de versión de protocolo; un estado
  viejo sin el campo se decodifica igual.

### AR.5 Memoria de reviews: lo que el autor contestó

Cuando PRBar ya revisó el PR (spec RM), `ReviewMemory.build` recibe además el autor del PR y junta, de la misma consulta
`reviewFeedback` que ya hace, **lo que el autor escribió después de la última review publicada por PRBar**: sus
comentarios generales y los cuerpos de sus reviews (no vacíos, sin bots). Las respuestas en los hilos de cada comentario
previo ya iban (RM.3.1). `previous-reviews.md` suma la sección "Replies from the PR's author since the last review", cada
texto neutralizado con `UntrustedText` y entre los marcadores `PREVIOUS_REVIEW (untrusted)` (cortado a
`maxRepliesLength`). Un comentario que cita el cuerpo de mi review entra igual: es texto no confiable. Sin commits nuevos,
`since-last-review.diff` dice "No changes since …" y está bien.

### AR.6 Estado nuevo: `answeredValid`

`PreviousStatus.answeredValid` ("Answered"): el comentario previo **no** se corrigió en el código, pero el autor contestó
con un argumento y Claude lo juzga válido. Si el argumento no es válido, el estado sigue `notFixed` y la nota responde al
argumento. El prompt de la etapa 1 (con memoria) y el schema suman el valor.

`RecommendedAction` sigue determinístico: `answeredValid` cuenta como `fixed` (no es pendiente). El motivo lo nombra
("1 answered"). El encabezado del draft: "Reviewed before at abc1234 · 2 fixed · 1 answered · 0 pending" (la parte
"answered" solo si hay). El resumen publicado en el idioma del PR (`previousSummary`) no lista los `answeredValid` como
pendientes. Decodificación tolerante como siempre (un valor desconocido es `unclear`). Web: etiqueta "Answered" en verde.

---

## HR — Lado de Respond: nunca publicar una respuesta que diga un fix que no pasó

### HR.1 Respuesta retenida

Una respuesta marcada (`reply`) con texto de un ítem que pidió fix (`implement`) **se retiene** (no se publica) si su
fix no terminó en un commit:

| Resultado del ítem | Motivo |
|---|---|
| `failed` | "Fix failed: <summary>" |
| `noChanges` | "The fix made no changes: <summary>" |
| sin resultado (la implementación falló, o se publicaron solo respuestas) | "The fix wasn’t made" |

Las respuestas puras (sin fix) y las de fixes `committed` se publican como hoy. Como las respuestas se publican **después**
del push (y un push fallido corta todo antes de publicar), un commit que no se pusheó nunca deja salir su respuesta. Un
Fix CI o un Resolve Conflicts nunca responden (sin cambios). Sin texto propio un fix fallido ya no publicaba nada
("Fixed in …" necesita el commit): no hay nada que retener.

Qué ítems "pidieron fix" lo fija el registro al implementar (`RespondRecord.attemptedFixes`): desmarcar Fix después de un
fix fallido no convierte su respuesta (escrita antes del fix) en una respuesta pura que sale.

Lo retenido **no se guarda**: se deriva del registro (`RespondHeldReplies.held(record)`) con la selección, el resultado y
lo publicado. Un registro viejo se ve igual. `RespondCounts.pendingReplies` no cuenta las retenidas (el botón "Post N
Replies"/"Retry Pending Replies" y la pregunta del push dicen la verdad).

### HR.2 Qué puede hacer el usuario

- **Ventana (pestaña Respond)**: en la revisión del diff, una nota "N replies will be held: their fix didn't make a
  commit". Al terminar (`done`), una tarjeta "Held Replies" con cada respuesta: el comentario, el motivo, el texto
  editable y **Post Reply Anyway** (confirma: "Post this reply as @cuenta? Its fix didn't make a commit."). **Retry Fix**
  vuelve a analizar el PR (lo de "Analyze Again": el comentario sigue sin respuesta en GitHub, así que entra de nuevo;
  un cuerpo de review anterior al último commit no vuelve a entrar, ver FeedbackFilter: se contesta a mano o con "Post
  Reply Anyway").
- **CLI**: `prbar respond show` marca la columna Reply como `held` y, con `--full`, la línea "Held: <motivo>"; `--json`:
  `RespondItemInfo.heldReason` y `RespondInfo.heldReplies` (opcionales). `prbar respond post-reply <pr> <item> [--text
  <texto>] [--yes]` publica una retenida (con `--text` cambia el texto antes). Reintentar el fix: `prbar respond <pr>`.
  El comando nuevo (`respondPostReply`) es solo de la Mac/CLI (el iPhone no lo tiene: `RemotePolicy` lo niega).
- **Notificación**: "Replies Posted — repo#N: fixes pushed and 2 replies posted; 1 reply held: its fix didn’t make a commit". El resumen de `done`
  dice lo mismo ("· 1 reply held").

`postHeldReply` publica fuera del scheduler (una llamada a la API), no corre si el PR tiene un job, y mientras publica
no arranca otro job, ni el chat, ni se descarta la corrida; guarda el texto en la
selección y la URL en `posted` en el acto, y actualiza el registro de `done`.

### HR.3 Permisos de Claude Code

Si la configuración de permisos del usuario niega una herramienta, el stream de `claude -p` lo dice de tres formas
(según versión): un evento `system`/`permission_denied`, un `tool_result` con `is_error` y un texto como "Permission to
read … has been denied" o "… denied by your permission settings", y `permission_denials` en el `result`.
`ClaudeStreamParser` emite `ClaudeStreamEvent.permissionDenied(tool:target:)` (una vez por herramienta y archivo).
`FixImplementer` los junta por fix: si el fix termina `failed`/`skipped` (o falla Claude) y hubo negaciones, el ítem
queda `failed` con el resumen "Claude Code’s permission settings block <archivo> (edit it yourself or change the
settings)" (rutas relativas al worktree, fuera de él solo el nombre; hasta 3, "and N more"). La salida de `Bash` no
cuenta (un test puede imprimir esas frases). Así el motivo de la respuesta retenida dice qué hacer: editarlo a mano o cambiar la configuración.

---

## Fuera de alcance

- Reintentar un solo fix dentro de la misma corrida (después del push el worktree ya no está): Retry Fix es un análisis
  nuevo.
- La web no muestra ni publica respuestas retenidas (solo ve `heldReplies` en el JSON).
- Reviews hechas a mano en GitHub (sin registro de PRBar) siguen sin memoria (RM).
