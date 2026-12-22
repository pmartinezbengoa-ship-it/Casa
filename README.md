# Casa

App móvil instalable (PWA) para organizar la casa entre dos: compra, tareas, gastos, facturas y calendario.

- `index.html`: toda la app. `cargar()` y `guardar()` son el único acceso a los datos, que por ahora se guardan en cada dispositivo.
- `sw.js`: funcionamiento sin conexión.
- `manifest.webmanifest` e `icons/`: instalación en el móvil.

- `supabase/`: base de datos (`esquema.sql`, `avisos.sql`, `recordatorios.sql`) y función `avisos`, que envía las notificaciones (sin "Verify JWT"; en Supabase su dirección es `/functions/v1/clever-action`).

Se publica con GitHub Pages desde la rama `main`. No hay que compilar nada.
