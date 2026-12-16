# Amigo secreto

Web estática (HTML + JS, sin dependencias) con base de datos en Supabase.

- Los participantes se inscriben sin cuenta: nombre, correo y sugerencias de regalo.
- El organizador entra con una clave para hacer el sorteo.
- Tras el sorteo, cada persona entra con su correo y ve a quién le regala y sus sugerencias.

## Archivos

| Archivo | Para qué |
| --- | --- |
| `index.html` | La web completa. |
| `.env` | URL y clave pública de Supabase, y el presupuesto. **Es lo único que debes editar.** No se sube a GitHub. |
| `.env.example` | Plantilla de `.env`, sin valores reales. |
| `build.mjs` | Genera `config.js` y la carpeta `dist/` a partir de las variables de entorno. |
| `vercel.json` | Le dice a Vercel cómo construir y qué carpeta publicar. |
| `assets/` | Logos oficiales de BROUK (lockup blanco para la cabecera navy e isotipo para el favicon). |
| `supabase/schema.sql` | Tablas, funciones y permisos de la base de datos. |

## 1. Crear la base de datos

1. Entra a tu proyecto en [supabase.com](https://supabase.com) (o crea uno nuevo).
2. Abre **SQL Editor > New query**, pega todo `supabase/schema.sql` y pulsa **Run**.
3. En una consulta nueva, define la clave del organizador (mínimo 8 caracteres):

   ```sql
   select public.amigo_definir_clave('tu-clave-aqui');
   ```

El script se puede ejecutar de nuevo sin perder datos. Para cambiar la clave, repite el paso 3.

## 2. Configurar la web

Las claves no se escriben en el código: van en variables de entorno y `build.mjs` genera `config.js` con ellas.

| Variable | Valor |
| --- | --- |
| `SUPABASE_URL` | URL del proyecto, como `https://abcdefghijkl.supabase.co` (**Project Settings > Data API**). |
| `SUPABASE_KEY` | Clave pública: `sb_publishable_...` o la `anon` (**Project Settings > API Keys**). |
| `PRESUPUESTO_MIN`, `PRESUPUESTO_MAX` | Opcionales. Presupuesto del regalo en pesos (por defecto 15000 y 20000). |

No uses nunca la `secret` ni la `service_role`: esas no deben estar en una web. `build.mjs` las rechaza.

**En tu equipo** (necesita Node 20.12 o superior):

```bash
cp .env.example .env      # y completa los valores
node build.mjs            # genera config.js y dist/
python3 -m http.server 8000 --directory dist
```

Abre `http://localhost:8000`. Cada vez que cambies `.env`, repite `node build.mjs`.

## 3. Desplegar

1. **GitHub:** sube el repositorio. `.env`, `config.js` y `dist/` están en `.gitignore`, así que las claves no se suben.
2. **Vercel:** importa el repositorio. `vercel.json` ya define el build (`node build.mjs`) y la carpeta publicada (`dist`).
3. En **Settings > Environment Variables** de Vercel crea `SUPABASE_URL` y `SUPABASE_KEY` (y el presupuesto si quieres cambiarlo). Si faltan, el deploy falla con un mensaje que lo dice.
4. Si cambias una variable en Vercel, haz **Redeploy** para que se aplique.

Solo se publican `index.html`, `config.js` y `assets/`. La clave pública queda visible en el navegador, como en cualquier web con Supabase; lo que protege los datos son el RLS y las funciones `amigo_*`.

## Cómo se usa

1. Comparte el enlace. Cada persona se inscribe con nombre, correo y sugerencias.
2. Tú abres **Soy el organizador** (al final de la página), entras con la clave y pulsas **Hacer el sorteo** (mínimo 3 personas).
3. Cada participante vuelve a la página, entra con su correo y pulsa **Ver a quién le regalo**.

Desde el panel del organizador también puedes quitar participantes (antes del sorteo), deshacer el sorteo y borrar todo para una nueva ronda.

## Qué debes saber

- **El correo es la única llave de cada participante.** Quien conozca el correo de otra persona puede entrar con él, ver su resultado y cambiar sus sugerencias. Para un grupo de confianza funciona; si quieres más protección, hay que agregar un PIN personal.
- **No se envían correos.** El correo solo identifica a cada persona; el organizador lo ve en su panel.
- **El sorteo ocurre dentro de la base de datos.** Ni la web ni el panel del organizador muestran la lista de parejas. Quien tenga acceso al panel de Supabase sí puede verla en la tabla `amigo_participantes`.
- **Las tablas no están expuestas.** Tienen RLS activado sin políticas; la web solo puede llamar a las funciones `amigo_*`, que validan todo.
- **Límites:** 200 participantes, 8 sugerencias por persona, 80 caracteres por sugerencia.

## Problemas comunes

| Mensaje en la web | Causa |
| --- | --- |
| "Falta configurar el sitio" | Faltan las variables de entorno o no se ejecutó `build.mjs`. |
| "La base de datos no está lista" | No se ejecutó `schema.sql`, o el proyecto no expone el esquema `public` en **Settings > Data API**. |
| "Supabase rechazó la clave del sitio" | `SUPABASE_KEY` está mal copiada. |
| "Aún no se define la clave del organizador" | Falta el paso 3 de la base de datos. |
| "Clave incorrecta" | La clave no coincide; cada intento fallido tarda un segundo a propósito. |

## Diseño

Sigue el sistema de marca BROUK: Montserrat, navy para la cabecera, papel para el fondo y naranja de acción solo en el botón principal de cada pantalla. Los logos son los archivos oficiales, sin modificar. Los colores y medidas están como variables al inicio del `<style>` de `index.html`.
