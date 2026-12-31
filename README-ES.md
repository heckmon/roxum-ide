# Roxum IDE

Roxum IDE es un editor de código y un mini IDE para Android, diseñado con un enfoque mobile-first y desarrollado con Flutter.

Incluye un completo backend basado en Alpine Linux, herramientas para Git/GitHub, asistencia mediante IA y amplias opciones de personalización, todo en una sola aplicación.

#### Roxum utiliza el potente paquete [code_forge](https://github.com/heckmon/code_forge) como motor del editor.

> [!NOTE]
> Este proyecto no es código basura generado automáticamente mediante IA. Claude, que aparece en la lista de colaboradores, fue incorporado mediante el PR [#76](https://github.com/heckmon/roxum-ide/pull/76).\<br>
> Por lo tanto, ya no se aceptan PR de baja calidad generados por IA ni PR para integrar proveedores de LLM. Próximamente se incluirá una nueva API de extensiones para permitir la incorporación de nuevos proveedores de LLM mediante extensiones.

## Disponibilidad

Actualmente, Roxum solo está disponible en Google Play Store y en las versiones publicadas en GitHub. Próximamente también se publicará en F-Droid y otras tiendas de aplicaciones.\<br>

\<a href="[https://play.google.com/store/apps/details?id=com.roxum](https://play.google.com/store/apps/details?id=com.roxum)">   \<img src="[https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png](https://play.google.com/intl/en_us/badges/static/images/badges/en_badge_web_generic.png)" height="60"> \</a>

---

## Extensiones

### Para desarrollar extensiones, consulta la [documentación](https://heckmon.github.io/roxum-ide/docs/Extension/intro).

Actualmente, solo hay [dos extensiones](https://github.com/heckmon/roxum-core) publicadas, que ofrecen compatibilidad con Python y C/C++. Próximamente se añadirán más extensiones.

---

## Novedades de la versión 3.0.0

- Se sustituyeron los compiladores y entornos de ejecución integrados por [Alpine Linux](https://alpinelinux.org/).
- Se añadió una API de extensiones JS/TS similar a la de VS Code. Crea y publica tus propias extensiones en el [registro de extensiones de Roxum](https://github.com/heckmon/roxum-extensions).
- Se corrigieron los errores de autenticación de Copilot y se añadió un nuevo indicador de uso.
- Se añadieron proveedores de IA de terceros mediante los PR #71, #72, #73, #75, #76 y #77.

---

### Galería

\<table>   \<tr>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/home.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/home.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag_diff.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ag_diff.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/rt-roxum.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/rt-roxum.jpg)" width="100%">\</td>   \</tr>   \<tr>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/alpine.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/alpine.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/mktplace.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/mktplace.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/diag.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/diag.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/accnt.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/accnt.jpg)" width="100%">\</td>   \</tr>   \<tr>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/explorer.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/explorer.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/lsp.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/lsp.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ai_cmpl.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/ai_cmpl.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/themes.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/themes.jpg)" width="100%">\</td>   \</tr>   \<tr>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/git_diff.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/git_diff.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/gguf.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/gguf.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/termenu.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/termenu.jpg)" width="100%">\</td>     \<td>\<img src="[https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/term.jpg](https://raw.githubusercontent.com/heckmon/android-arm64-shared-libraries/refs/heads/main/scrnshots/term.jpg)" width="100%">\</td>   \</tr> \</table>

---

## Compilar desde el código fuente

Clona este repositorio y sigue estos pasos:

Asegúrate de instalar las herramientas necesarias para el desarrollo con Flutter y Android antes de comenzar.

### Ejecutar la aplicación en un emulador o dispositivo físico:

```bash
flutter run
```

### Generar el APK:

```bash
flutter build apk --release
```

El archivo APK se generará en el directorio `build`.

---

Agradecimientos especiales ♥️

- [@MaximoMachado](https://github.com/MaximoMachado) — Ayudó a financiar el lanzamiento en Google Play Store.
