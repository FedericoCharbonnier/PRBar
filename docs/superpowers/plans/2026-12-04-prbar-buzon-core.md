# PRBar: Buzón — núcleo (sin UI) — Plan

Spec: `docs/superpowers/specs/2026-12-04-prbar-buzon-design.md`. API: `buzon-claude/docs/superpowers/specs/2026-12-04-buzon-charlas-design.md`.
Alcance: PRBarCore + el cableado en `AppModel`. Las pantallas (SwiftUI) las hace otro plan, sobre la API de `MailboxStore`.

## Tareas

1. **Config y token.** `MailboxSettings` (`serverURL`, `contextFolders`) en `AppConfig.mailbox` (opcional, decodificación
   tolerante). Token en `SecretStore` con la clave `mailbox.token` (`MailboxStore.tokenKey`). Tests: ida y vuelta de
   `config.json`, config vieja sin `mailbox`.
2. **Modelos y cliente.** `MailboxModels.swift` (`CharlaSummary`, `CharlaDetail`, `MailboxTurno` con su payload,
   `MailboxAutoSettings`, pedidos). `MailboxClient` sobre `HTTPTransport`, un método por ruta, `MailboxError` con el `code`
   del server (`auto_disabled`, `paused`, `limit`, `too_soon`, `closed`, `forbidden`, `not_found`, `invalid`,
   `unauthorized`, `network`). Tests con `FakeTransport`: cada ruta, decodificación, mapeo de errores.
3. **Responder.** `MailboxPrompts` (rol, reglas, la charla en un bloque de `PromptFence`, la instrucción del usuario en el
   bloque `USER`), `MailboxTurnDraft` + su JSON Schema, `MailboxResponder` sobre `ClaudeRunner.run(_:as:)`: Read/Grep/Glob
   solo con carpeta de contexto (cwd = esa carpeta), sin herramientas y con un cwd vacío si no. Modo `draft` devuelve el
   borrador; `auto` publica con `auto: true` y un 409 sube sin reintentar. También arma una propuesta desde texto libre.
   Log propio (`mailbox.log`), actividad `.mailbox`, etapa "mailbox" en el libro de uso. Tests con `FakeStreamingRunner`.
4. **Store.** `MailboxStore` (`@MainActor`, `ObservableObject`): consulta cada 30 s, backoff a 2 min tras 3 errores de red,
   401 corta y queda en `invalidToken`; `badgeCount`; notificación una vez por charla y turno (`NotificationKind.mailbox`);
   detalle bajo demanda; borradores, envío manual, crear charla, auto, reanudar, cerrar, probar conexión, guardar/borrar
   configuración. Corridas de Claude en un `JobScheduler` de 1 lugar con clave = id de charla.
5. **Disparo automático.** Después de cada consulta: `your_turn` + `my_auto.enabled` + sin pausa + sin corrida → corrida
   `auto`. Nunca dos corridas para la misma charla, ni dos automáticas para el mismo turno.
6. **Cableado.** `AppModel.mailbox`, arranque en `bootstrap`, refresco al abrir el popover, parada al salir, Stop en
   Activity, clic en la notificación (`NotificationTarget.mailbox`), sin push al iPhone (fuera de alcance).
7. **Verificación.** `swift build` y `swift run PRBarTests`.
