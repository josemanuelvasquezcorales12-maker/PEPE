# Lector para Chavín — Visor CAD `.DWG` (Grosores LWT/CTB, Fondo y Acotado Lineal)

## Novedades en esta versión (v3)
- **Pantalla de inicio personalizada:** Al abrir la app muestra el título **`LECTOR PARA CHAVIN`** con diseño técnico CAD y transición fluida al visor (también permite tocar la pantalla para entrar al instante), además de configurar el nombre de la app en Android como **Lector para Chavín**.

## Funciones completas incluidas
1. **Apertura directa de `.dwg` y `.dxf` en el celular (100% offline)** mediante motor nativo GNU LibreDWG (`libdwg_bridge.so`).
2. **Grosores reales de AutoCAD (`LWT` y `.ctb`)**:
   - Botón rápido **`LWT: ON / OFF`** y multiplicador de escala visual (`0.5x` a `4.0x`).
   - Modo **Grosor del Plano (LWT)** y modo **Por Color (Estilo CTB)**.
3. **Color de fondo personalizable**:
   - Fondos predefinidos y selector **RGB** con inversión automática de contraste para el **Color 7**.
4. **Acotado Lineal (solo longitudes)**:
   - Modos **Alineada**, **Horizontal** ($\Delta X$) y **Vertical** ($\Delta Y$) con imán de precisión **OSNAP** (puntos finales y medios).

## Cómo generar tu `.apk` gratis en la nube (3-4 minutos)
1. Sube todos los archivos de este `.zip` a un repositorio en [github.com](https://github.com) (incluyendo `.github/workflows/build_apk.yml`).
2. Entra a **Actions** -> **Compilar APK Lector para Chavin** -> **Run workflow**.
3. Descarga el artefacto **`Lector-Para-Chavin-APK-v3`** e instala **`app-release.apk`** en tu celular Android.
