---
name: docs-sync
description: Mantiene al día la documentación propia del repo (CLAUDE.md, README, docs/, .env.example) cuando un cambio la deja desactualizada. Úsalo SIEMPRE antes de cerrar una tarea que tocó dependencias, migraciones, modelos, endpoints, rutas, variables de entorno, comandos, CI o la estructura de apps, aunque el usuario no lo pida. Úsalo también cuando el usuario pida revisar, auditar o poner al día la documentación de un repo, o pregunte si los docs siguen reflejando el código. Corrige solo lo que el cambio dejó falso: no crea archivos, no añade changelogs ni secciones de novedades. No aplica a repos bajo ~/Projects/fluidattacks/.
---

# Docs sync

La documentación de un repo vale exactamente lo que valga su parte menos fiable.
Un `CLAUDE.md` que dice Django 5.1 cuando el repo va por 6.0, o un README con un
comando que ya no existe, es peor que no tener nada: hace que la siguiente sesión
(tuya o de otra persona) trabaje sobre una premisa falsa y pierda tiempo
descubriéndolo.

Este skill hace una sola cosa: después de un cambio, encontrar qué afirmaciones de
los docs del repo se volvieron falsas y arreglarlas. Nada más.

## Lo que este skill NO hace

Importante, porque el impulso natural es hacer de más:

- **No crea archivos.** Ni changelogs, ni logs diarios, ni `docs/` nuevos, ni ADRs.
  Si un doc no existe, no es trabajo de este skill inventarlo (la excepción es
  `CLAUDE.md`, que se crea con el skill `init` y solo una vez por repo).
- **No añade secciones nuevas** a docs existentes, salvo que el cambio haya
  introducido algo que la estructura del doc claramente ya contempla (una app
  nueva en una tabla de apps, una variable nueva en `.env.example`).
- **No registra historial.** Sin fechas, sin "cambios recientes", sin "actualizado
  el X". El historial es git.
- **No reescribe docs enteros** ni los "mejora" de paso. Si ves algo desactualizado
  que tu cambio no causó, dilo en el chat en una línea y sigue. Auditar el repo
  entero es otra tarea.

Si al terminar no había nada desactualizado, la respuesta correcta es no tocar
nada y decirlo en una línea.

## Exclusión

Nada de esto aplica a repos bajo `~/Projects/fluidattacks/`. El script sale con
código 2 si detecta esa ruta.

## Paso 1: qué cambió y qué docs hay

```bash
python3 ~/.claude/skills/docs-sync/scripts/docs_scan.py
```

Devuelve JSON con `changed_files` (todo lo que la rama tocó respecto a la rama
base, incluido lo que aún no está commiteado), `docs_in_repo` y `signals`: los
archivos cambiados agrupados por el tipo de afirmación que suelen invalidar.

Ejecútalo desde el repo o pásale `--cwd`. Si la rama base no es la que detecta,
pásale `--base`.

Si `signals` sale vacío y ningún archivo cambiado es estructural, lo más probable
es que no haya nada que sincronizar. Comprueba el diff por encima y termina.

## Paso 2: de cada señal a la afirmación concreta que verificar

Aquí está el trabajo real. Cada señal apunta a un tipo de afirmación que suele
quedar obsoleta. No leas los docs enteros buscando errores: busca estas cosas.

| Señal | Qué suele quedar falso en los docs |
|---|---|
| `deps` | Tablas de stack con versiones. Instrucciones de instalación. Menciones a la librería que subió o desapareció. Si el manifiesto se movió o se consolidó, las rutas que los docs citan. |
| `migrations` | Descripciones del esquema, campos y relaciones. Pasos de deploy que enumeran migraciones. Notas de "pendiente de aplicar". |
| `models` | Listas de campos, tipos, constraints, PKs. Diagramas o tablas de entidades. Reglas de negocio documentadas sobre esos modelos. |
| `routes` | Listas de endpoints y su contrato. Rutas de ejemplo. Qué endpoints son públicos frente a autenticados. Contratos de request y response. |
| `env` | `.env.example` (variable nueva, renombrada o eliminada). Tablas de configuración. Valores por defecto documentados. |
| `ci` | Comandos de build, test y deploy. Descripción del pipeline. Puertos, servicios y nombres de contenedores. URLs de despliegue. |
| `commands` | El bloque de comandos del `CLAUDE.md` y del README: cómo se corren tests, lint, typecheck, dev server, migraciones. |

Además, revisa siempre estas dos cosas si el cambio las afecta, porque son las que
más descolocan a la siguiente sesión:

- **Estructura de apps o módulos**: si creaste, renombraste o eliminaste una app,
  paquete o carpeta de primer nivel, el árbol que suele haber en `CLAUDE.md`
  quedó mal.
- **Reglas y convenciones**: si el cambio establece o rompe una convención que el
  `CLAUDE.md` documenta (contrato de errores, patrón de permisos, dónde va la
  lógica), actualízala o el documento pasa a mentir sobre el propio código.

## Paso 3: verificar contra el código, no contra la memoria

Antes de escribir una corrección, confirma el valor real. Una versión que crees
recordar del turno anterior no sirve: léela del manifiesto. Un endpoint, léelo del
router. Una variable, léela del settings.

```bash
grep -n "django-allauth" backend/requirements/base.txt
grep -rn "path(" backend/*/urls.py
```

Corregir un dato desactualizado por otro dato inventado es el peor resultado
posible de este skill, porque el doc mantiene su apariencia de fiabilidad.

## Paso 4: editar quirúrgicamente

Usa `Edit`, no `Write`. Cambia la línea o la celda que quedó falsa y nada más. El
diff de docs de un PR debería poder leerse en diez segundos y que cada línea se
corresponda con algo que el PR cambió de verdad.

Respeta el estilo del doc que tocas: si la tabla de stack usa una fila por capa,
sigue esa forma. Si el README escribe los comandos con `make`, no los cambies a
`npm run` porque a ti te salga así.

Aplican las reglas globales: español, segunda persona, sin guion largo, y el
copy en el idioma en que ya esté escrito el doc.

## Paso 5: decirlo

Una línea al final de tu respuesta con lo que sincronizaste, no un informe:

`Docs: CLAUDE.md (versión de allauth), backend/.env.example (SOCIALACCOUNT_KEY).`

Si no había nada: `Docs: sin cambios, nada quedó desactualizado.`

## Cuando el usuario pide una revisión completa

Si te piden auditar la documentación de un repo (no sincronizar un cambio
concreto), el alcance es otro: recorre `docs_in_repo` entero y contrasta cada
afirmación verificable contra el código. Reporta primero lo que encuentres y
espera a que te digan qué arreglar, en lugar de editar todo de golpe. Para eso
existe también el skill `claude-md-management:claude-md-improver` si el objetivo
es solo el `CLAUDE.md`.
