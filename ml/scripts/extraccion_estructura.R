# =============================================================================
# 01 - Extracción del DW y estructura del dataset
# Crea: pedidos, cardinalidad
# =============================================================================

# Lectura del dataset (resultado de pedidos.sql sobre OLIST_DW)
pedidos <- read.csv("datos/pedidos.csv", stringsAsFactors = FALSE, na.strings = "")

# Dimensiones: filas y columnas
dim(pedidos)

# Tipos de dato de cada columna
str(pedidos)

# Cardinalidad: cuántos valores distintos tiene cada columna
cardinalidad <- data.frame(
  Columna = names(pedidos),
  Valores_distintos = sapply(pedidos, function(x) length(unique(x))),
  row.names = NULL
)
cardinalidad <- cardinalidad[order(cardinalidad$Valores_distintos), ]
cardinalidad

# SOLO PRUEBA

# Comprobar que quedó un pedido por fila (queda en 0 repetidos)
# sum(duplicated(pedidos$ORDER_ID))

# Pedidos sin dato de entrega a tiempo (los 2087 que no se entregaron)
# sum(is.na(pedidos$A_TIEMPO))