# LuafvLeak

**Fuga de memoria del núcleo en Windows 11 (`luafv.sys`, etiqueta `Luaf`): se acumulan archivos abiertos en System cada vez que arranca un programa viejo de 32 bits.** Este script revisa si tu PC lo hace, dice qué programa lo causa y puede abrirlo sin la falla.

Es un solo archivo de PowerShell. No pide administrador, no instala nada y no toca el registro ni los controladores.

*[Read in English](README.md)*

## Comprobalo en tu PC

Primero, el chequeo de sólo lectura. No cambia nada:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\LuafvLeak.ps1
```

Salida real en la notebook afectada (la coma o el punto decimal depende del idioma de tu Windows):

```text
Windows         : 26H2 26300.10251
LuafvVersion    : 10.0.26100.9949
HoursSinceBoot  : 27,5
MatchingHandles : 38362
PerHour         : 1396
LuafPoolMB      : 37,7
Verdict         : Likely affected. Confirm with -SelfTest (it leaks a little on an affected PC), then find the program
                  with -Watch 120.
```

| Código de salida | Qué significa |
|---|---|
| 0 | Terminó. Leé `Verdict`: «No clear sign yet» no prueba que tu PC esté bien. |
| 1 | PowerShell frenó con un error, por ejemplo un parámetro mal escrito. |
| 3 | Incompleto: algo no se pudo leer. La salida dice qué quedó `unknown` y por qué. |

Una sesión restringida o aislada puede negar alguna lectura con «Acceso denegado». En ese caso el script muestra todo lo que sí leyó, nunca dice que tu PC está bien y sale con 3.

## Confirmalo con la autoprueba

**Antes de correrla:** en una PC afectada la autoprueba también pierde, unos 100 archivos abiertos que quedan hasta que reinicies. Con `-WhatIf` ves qué haría sin hacerlo.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\LuafvLeak.ps1 -SelfTest
```

Arma programas chicos de prueba, los abre, cuenta lo que Windows deja abierto y los borra. Si dice `Affected : True`, tu PC tiene la falla.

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

- Sin nada más: revisa la PC y sólo lee.
- `-SelfTest`: comprueba si tu PC pierde memoria. Si la tiene, deja unos 100 archivos abiertos hasta reiniciar.
- `-Watch 120`: durante 120 segundos, dice qué programas lo causan.
- `-Inspect programa.exe`: dice si ese programa lo causaría.
- `-Run programa.exe -Arguments "/x"`: lo abre sin la falla, sólo esa vez.

## Cómo se arregla

1. **Actualizá el programa.** Para Git, instalá Git para Windows 2.53 o posterior.
2. **Si no hay versión nueva,** abrilo con `-Run`. No cubre a los programas que ese programa abra, así que para Git no sirve.
3. **Reiniciá una vez** para recuperar la memoria ya perdida.

Ojo con `-Run`: si el programa guarda cosas en `Archivos de programa`, va a recibir «acceso denegado».

## Dónde se probó

En una notebook con Windows 11 26H2 (compilación 26300.10251), Windows PowerShell 5.1 de 64 bits y sin permisos de administrador. No se probó en otras PC, en Windows 10 ni en PowerShell 7.

Las pruebas que no abren programas de prueba:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\run-tests.ps1 -SkipLeakTests
```

Sin `-SkipLeakTests` las pruebas también corren la autoprueba, que en una PC afectada deja unos 100 archivos abiertos hasta reiniciar.

Si te ahorró tiempo, una estrella ayuda a que otras personas lo encuentren.
