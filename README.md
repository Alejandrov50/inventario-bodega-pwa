# Inventario PWA

## Requisitos
Node.js 20.19+ o 22.12+, npm y un proyecto Supabase.

## Instalación
```bash
npm install
cp .env.example .env
# completa PUBLIC_SUPABASE_URL y PUBLIC_SUPABASE_ANON_KEY
```
Ejecuta `supabase/schema.sql` en Supabase > SQL Editor.

## Desarrollo
```bash
npm run dev
npm run check
npm run build
```

## Cloudflare
Este proyecto usa `@sveltejs/adapter-cloudflare`. Para el flujo actual recomendado:
1. Sube el repositorio a GitHub.
2. En Cloudflare, crea un proyecto Workers conectado al repositorio.
3. Build command: `npm run build`.
4. Añade `PUBLIC_SUPABASE_URL` y `PUBLIC_SUPABASE_ANON_KEY` como variables de entorno de build/runtime.
5. Despliega y prueba en HTTPS.

Si tu cuenta sigue usando Cloudflare Pages clásico, revisa el flujo de compatibilidad vigente para SvelteKit; Cloudflare está orientando los nuevos proyectos hacia Workers. No fuerces el directorio de salida de Pages sin validar la versión del adaptador.

## Formato del catálogo
Encabezados aceptados: `codigo_barras`, `nombre`, `categoria`, `stock_teorico`.
También acepta alias `codigo`, `código`, `ean`, `producto`, `articulo`, `categoría`, `stock`, `existencia`.

## Notas operativas y seguridad
- La app usa IndexedDB para la cola local. No borres los datos del sitio ni desinstales la PWA hasta que el indicador diga Sincronizado.
- La cola se envía al recuperar conexión, cada 3 s y al acumular 5 eventos.
- Para cámara, linterna y PWA se requiere HTTPS (localhost sirve en desarrollo).
- El audio requiere una primera interacción del usuario en algunos navegadores.
- La API BarcodeDetector no está disponible en todos los navegadores; el fallback ZXing se carga dinámicamente.
- La política SQL inicial permite acceso compartido a cualquiera que posea la clave pública. Es útil para una prueba controlada, pero no es apropiada para inventario confidencial en producción. Configura Auth/RLS por organización y restringe importación de catálogo antes de operar con datos reales.
- El rol supervisor debe asignarse en `app_metadata` con Admin API desde un entorno seguro. No uses `service_role` en el navegador.
- La importación hace upsert; no elimina productos que no estén en el archivo.
- No se promete funcionamiento offline del servidor: la captura queda local y se sincroniza cuando hay red.
