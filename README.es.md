# LuafvLeak

**Windows 11 puede perder memoria del núcleo cada vez que arranca un programa viejo de 32 bits. Este script te dice si tu PC lo hace, qué programa lo causa y cómo evitarlo.**

Es un solo archivo de PowerShell. No pide administrador, no instala nada y no toca el registro ni los controladores.

*[Read in English](README.md)*

## Comprobalo en tu PC

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\LuafvLeak.ps1 -SelfTest
```

Si dice `Affected : True`, tu PC tiene la falla. En ese caso, la prueba deja unos 100 archivos abiertos hasta que reinicies.

![Archivos sin soltar en System después de 15 aperturas, cinco vueltas por caso](results/chart.svg)

Cada vuelta está en [`results/`](results/README.md), también las que tuvieron ruido.

## El problema

En las versiones afectadas, cada arranque de un programa de 32 bits **sin manifiesto** deja archivos abiertos en el proceso System (PID 4). Quedan ahí hasta reiniciar y ocupan memoria. La falla está en la virtualización de archivos de UAC (`luafv.sys`), una función de compatibilidad que Windows activa justo para esos programas.

Podés tener uno sin saberlo: **Git Credential Manager 2.6.1**, que vimos con Git para Windows 2.49, se abre cuando Git consulta o sube algo por HTTPS.

## Lo que medimos

Una notebook con Windows 11 26H2, compilación 26300.10251. Cinco vueltas alternadas de 15 arranques:

| Git Credential Manager | Pérdidas por vuelta | Tiempo por arranque (mediana) |
|---|---|---|
| 2.6.1, 32 bits | 30, 32, 30, 30, 30 | 344 ms |
| 3.0.2, 64 bits | 0, 0, 0, 0, 4 | 218 ms |

El detalle, las fuentes y los límites completos están en el [README en inglés](README.md).

## Cómo se usa

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\LuafvLeak.ps1
```

- Sin nada más: revisa la PC y sólo lee.
- `-SelfTest`: comprueba si tu PC pierde memoria.
- `-Watch 120`: durante 120 segundos, dice qué programas lo causan.
- `-Inspect programa.exe`: dice si ese programa lo causaría.
- `-Run programa.exe -Arguments "/x"`: lo abre sin la falla, sólo esa vez.

## Cómo se arregla

1. **Actualizá el programa.** Para Git, instalá Git para Windows 2.53 o posterior.
2. **Si no hay versión nueva,** abrilo con `-Run`. No cubre a los programas que ese programa abra, así que para Git no sirve.
3. **Reiniciá una vez** para recuperar la memoria ya perdida.

Ojo con `-Run`: si el programa guarda cosas en `Archivos de programa`, va a recibir «acceso denegado».
