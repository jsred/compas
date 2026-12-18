# Compás

Controlá Spotify desde la barra de menú de macOS. Compás muestra la portada y el tema actual, guarda playlists en tu Mac y admite las teclas multimedia.

## Instalar y actualizar

Necesitás una Mac con Apple Silicon y macOS 13 o posterior.

1. Descargá el ZIP de Compás desde [GitHub Releases](https://github.com/jsred/compas/releases) o usá la copia que te compartieron.
2. Descomprimilo y mové **Compás.app** a Aplicaciones antes de abrirlo. Las compilaciones locales tienen firma ad hoc y carecen de notarización de Apple. macOS puede solicitar autorización en Privacidad y seguridad.
3. Abrí la nota musical de la barra de menú. Con Spotify de escritorio abierto ya podés controlar la reproducción.
4. Cuando quieras revisar si hay una versión nueva, usá **Opciones → Buscar actualizaciones…**. Si hay una compatible, podés revisar las novedades y elegir si la instalás. Compás se reinicia al completar la instalación.

La consulta y la instalación se hacen a pedido. Hasta que se publique el primer catálogo, Compás indica que todavía no hay versiones disponibles. **Actualizar Soloist** controla únicamente el motor de reproducción.

## Funciones opcionales

- Para escuchar directamente en esta Mac, elegí **Opciones → Instalar Soloist** y luego **Conectar Soloist**. Usá tu propia [clave de Soloist](https://developer.spotify.com/dashboard/soloist) y elegí Compás Mac en los dispositivos de Spotify.
- Para buscar en el catálogo, abrí **Buscar en Spotify…** con ⌃⌥F. En **Conectar Spotify…** vas a encontrar la dirección de redirección y las instrucciones para configurar tu Client ID.
- **Opciones → Abrir Compás con teclas multimedia** habilita un auxiliar de inicio de sesión para abrir el menú cuando no hay un reproductor activo.

## Compilar y probar

Con las herramientas de línea de comandos de Xcode instaladas, ejecutá `./build.sh`. La primera compilación descarga el SDK de [Sparkle](https://sparkle-project.org/) y comprueba su SHA-256. El resultado queda en `build/Compás.app`.

- `./test.sh` prueba los controles, el menú, las preferencias de actualización y los datos de Spotify.
- `./verify-live.sh` comprueba la conexión con una sesión activa de Soloist que tenga una portada y playlists guardadas.

## Publicación manual

Cada versión estable usa una etiqueta `vX.Y.Z`. Sparkle compara el número entero de compilación. No hay tareas de publicación al hacer un push.

1. Para una versión nueva aumentá `CFBundleShortVersionString` y `CFBundleVersion` en `Info.plist`. Por ejemplo, después de 1.0.0 (1) podés usar 1.0.1 (2). Escribí las novedades en `releases/1.0.1.md`.
2. Ejecutá `./release.sh prepare` para probar, compilar y verificar el ZIP en `build/releases/vX.Y.Z/`. Este paso no necesita la clave de publicación.
3. Guardá los cambios en un commit y subilo a la rama `main` del repositorio. Cuando decidas publicar, ejecutá `./release.sh publish` con GitHub CLI autenticado. Ese comando vuelve a compilar, firma y verifica los archivos y crea la versión pública en GitHub con el ZIP y su `appcast.xml`. Para ensayar la firma sin publicar podés usar `./release.sh sign`.

El catálogo apunta al ZIP de la etiqueta exacta. La app consulta el catálogo de la última versión estable. Conservá juntos los dos archivos de cada publicación. Para corregir una versión publicada, prepará otra con un número de compilación mayor.

La clave privada Ed25519 de distribución está en el Llavero del responsable de publicar, en la cuenta de Sparkle `jsred.compas`. El Llavero puede pedir permiso a `generate_appcast` o `sign_update`. Conservá una copia de seguridad privada de esa clave siguiendo la [guía de Sparkle](https://sparkle-project.org/documentation/). El proyecto incluye sólo la clave pública. Una clave nueva no permite actualizar las instalaciones que confían en la anterior.
