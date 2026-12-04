# PRBar: `prbar mailbox` (el Buzón desde la terminal) — Diseño

Fecha: 2026-12-04
Estado: aprobado (diseño de comandos del usuario); comportamientos y exit codes fijados acá
Depende de: [2026-12-04-prbar-buzon-design.md](2026-12-04-prbar-buzon-design.md) (el Buzón en PRBar 1.9.0).

## Objetivo

Configurar el Buzón y manejar mis ajustes por charla desde `prbar`, igual que `prbar slack`: la CLI le manda un
`AppCommand` a la app por el socket y la app usa los mismos métodos de `MailboxStore` que la UI.

Fuera de alcance: escribir, pedir borradores, enviar turnos o crear charlas. Eso se hace con Claude y el MCP del
buzón.

## Comandos

```
prbar mailbox show                  # URL del server, usuario conectado, estado de la conexión (nunca el token)
prbar mailbox url <URL>             # guarda la URL del server
prbar mailbox token [--stdin]       # guarda el token (prompt sin eco o stdin) en el Keychain y lo prueba
prbar mailbox check                 # Probar conexión (GET /api/me) → "Connected as <name>."
prbar mailbox clear [--yes]         # borra URL, token y carpetas de contexto (pide confirmación salvo --yes)
prbar mailbox list [--waiting|--closed] [--json]   # las charlas como la lista del popover, con su estado
prbar mailbox open <id>             # abre esa charla en el popover
prbar mailbox auto <id> on|off [--max N] [--pause objection,close,unsure|none]
prbar mailbox resume <id>           # Reanudar una charla pausada
prbar mailbox folder <id> <path> | --clear         # carpeta local de contexto para mi Claude
```

Todos aceptan `--json` (`{"schemaVersion": 1, "data": …}`) y siguen las reglas de docs/cli.md.

## Idioma

La salida de `prbar` es en inglés; el Buzón conserva sus sustantivos ("charla", "Buzón"). Los estados de la lista
se traducen en la CLI (el chip "Te toca responder" es "Your turn to reply"). `--json` lleva valores estables
(`chip`: `reply`, `confirm`, `auto`, `paused`, `answered`, `closed`, `autoFailed`; `status` y `pausedReason` como
los manda el server).

## Comportamiento

- **show**: `MailboxInfo` (`serverURL`, `hasToken`, `configured`, `connection`: `notConfigured` | `connecting` |
  `connected` | `offline` | `invalidToken`, `problem`, `user`, `waiting` = el contador del ícono, `lastRefresh`).
  No consulta al server: muestra el estado del store. Nunca incluye el token.
- **url**: valida (`http`/`https` con host) y guarda con `saveSettings(serverURL:token: nil)`; el store vuelve a
  empezar (olvida la lista y consulta de nuevo). Sin token, sugiere `prbar mailbox token`.
- **token**: como `prbar slack token set`. Sin `--stdin` y con terminal pregunta sin eco; sin terminal exige
  `--stdin`. Nunca va en la línea de comandos ni vuelve de la app. Se guarda en el Keychain (`mailbox.token`) con la
  URL configurada (o la por defecto si no hay ninguna) y se prueba (`GET /api/me`). Si la prueba falla, el token queda
  guardado y el error lo dice ("Token saved, but the test failed: …").
- **check**: `testConnection` con la URL y el token guardados → `MailboxCheckInfo` (`user`, `serverURL`).
- **clear**: `clearSettings()`. Confirma siempre: en una terminal pregunta; sin terminal (o con `--json`) hace falta
  `--yes` (exit 4). La app vuelve a exigir `confirmed`. Sin nada configurado → exit 6.
- **list**: consulta al server primero (como al abrir el popover) y devuelve `[CharlaInfo]` filtrado como el popover:
  por defecto Abiertas, `--waiting` = Te esperan (la condición del contador, incluye un auto que falló), `--closed`
  = Cerradas. Sin conexión no muestra la lista vieja: falla.
- **open**: busca la charla (después de consultar), pone `openRequest` y muestra el popover → `MailboxOpenInfo`
  (`charla`, `shown`). Si el popover no se pudo mostrar, la charla queda pedida para la próxima vez que se abra.
- **auto**: arma mis ajustes de esa charla y los guarda con `saveAuto` (`PUT /api/charlas/:id/auto`), como Guardar en
  Auto-respuesta. `on|off` es obligatorio; `--max` (1–20) cambia el máximo; `--pause` fija exactamente las pausas
  listadas (`none` = ninguna). Lo que no se pasa queda como está: el máximo sale de la lista y las pausas del detalle
  de la charla (`GET /api/charlas/:id`, solo si no se pasa `--pause`; ese GET la marca leída, como abrirla). La carpeta
  de contexto no cambia. Prender el auto sin `claude` disponible falla (como el interruptor deshabilitado de la UI).
  Devuelve `CharlaAutoInfo`.
- **resume**: solo una charla pausada; `POST /api/charlas/:id/resume` → `CharlaInfo` actualizado.
- **folder**: la ruta se hace absoluta en la CLI (`~`, relativa al directorio actual) y la app verifica que sea una
  carpeta. Solo local (`MailboxSettings.contextFolders`). `--clear` la quita. Devuelve `MailboxFolderInfo`.

Los ids de charla son exactos (los que muestra `list`).

## Exit codes

| Código | Cuándo |
|---|---|
| 0 | OK |
| 1 | Sin conexión con el server u otro error del server |
| 2 | URL inválida, token vacío, `--max` fuera de 1–20, pausa desconocida, carpeta que no existe, `token` sin terminal y sin `--stdin`, `folder` sin ruta ni `--clear` |
| 3 | PRBar no disponible |
| 4 | `clear` sin `--yes` y sin terminal |
| 5 | No hay una charla con ese id |
| 6 | El Buzón no está configurado (falta URL o token), el server rechazó el token (401), la charla está cerrada (`auto`), `resume` de una charla que no está pausada, prender el auto sin `claude`, `clear` sin nada configurado |
| 130 | Contestaste que no a `clear` |

## Seguridad

- El token viaja de la CLI a la app (stdin o prompt sin eco), nunca al revés; la app solo loguea el nombre del
  comando (`mailboxTokenSet`). `mailboxTokenSet` corre hasta el final aunque la CLI se vaya (como `slackTokenSet`).
- Todos los comandos `mailbox*` están denegados desde el iPhone (`RemotePolicy`).
- Los mensajes de error del server pasan por el redactor del store (sin el token).

## Protocolo

Los casos de `AppCommand` se agregan sin subir `CommandProtocol.version`: una app vieja contesta
`unknownCommand` ("prbar is newer. Restart PRBar…"), como con `prbar session`.

## Paridad con la UI

`UIActionInventory` mapea a `mailbox …` los controles que ahora tienen equivalente: Settings › Buzón (URL, Token,
Guardar y probar, Probar conexión, Borrar configuración…), Auto-respuesta (interruptor, máximo, las tres pausas,
Guardar), Pausar y Reanudar de la charla, la carpeta de contexto (Elegir…, Quitar) y el refresco de la lista. Lo de
escribir (borrador, instrucción, Enviar, Nueva charla) sigue sin CLI.

## Tests

- Parseo: cada subcomando arma su `AppCommand`; validaciones (`--max`, `--pause`, `folder` sin ruta).
- Por el socket con `FakeActions`: render de `show` y `list`, `--json`, exit codes, `clear` con y sin terminal.
- `MailboxStore` con un `MailboxAPI` falso: cada acción, los errores → `CommandFailure` y sus códigos.
- Dispatcher, paridad CLI ↔ `AppCommand`, `RemotePolicy`.
