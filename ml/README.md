# Modelo de ML (proyecto #3)

Predice si un pedido va a recibir una reseña negativa (1 o 2 estrellas). El proyecto se trabaja en
**R**, con RStudio y Quarto.

## Datos

| Archivo | Qué es |
|---|---|
| `datos/pedidos.sql` | Consulta a `OLIST_DW`: una fila por pedido con reseña |
| `datos/pedidos.csv` | Resultado de la consulta: 97 917 pedidos, 18 columnas |

El CSV sí va en el repo (es la excepción en el `.gitignore`), para que cada integrante lo tenga con un
`git pull` sin tener que conectarse a la base. Se carga en `scripts/extraccion_estructura.R`:

```r
pedidos <- read.csv("datos/pedidos.csv", stringsAsFactors = FALSE, na.strings = "")
```

## Cómo trabajar

1. Hacer `git pull` y abrir `ml.Rproj` en RStudio. Así el directorio de trabajo queda en `ml/` y las
   rutas funcionan sin `setwd()`.
2. Cada integrante programa y prueba su parte en su script de `scripts/`.
3. Cuando funciona, el código pasa a su sección de `proyecto3.qmd`, con una tabla, un gráfico o una
   cifra y un texto corto. El código queda plegado («Ver código»).
4. Los gráficos para las láminas se guardan en `figuras/`.
5. Para generar el documento, abrir `proyecto3.qmd` y presionar **Render**.

El objeto `pedidos` lo crea el script de extracción y lo usan todos los demás. No hay que cambiarle
el nombre.

## Variable objetivo

`resena_negativa`: vale 1 si `PUNTAJE_RESENA` es 1 o 2, y 0 si es de 3 a 5.
En el dataset hay 13 894 pedidos con reseña negativa de 97 917 (14,2 %).

## Modelos y paquetes de R

| Modelo | Paquete |
|---|---|
| Regresión logística | `glm()` (viene con R) |
| Random Forest | `randomForest` o `ranger` |

Son dos modelos, como pide el enunciado.

Para la evaluación (matriz de confusión, ROC/AUC): `caret` y `pROC`.
