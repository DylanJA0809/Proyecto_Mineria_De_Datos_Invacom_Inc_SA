# =============================================================================
# Codificación, partición, imputación y escalado (Dylan)
# Necesita: datos/pedidos.csv (lee su propia copia, sin rellenar)
# Crea: entrenamiento, prueba             (para Random Forest, sin escalar)
#       entrenamiento_log, prueba_log     (para la regresión logística, escalados)
#       tabla_particion, tabla_imputacion, tabla_categorias, tabla_escalado
# =============================================================================

library(caret)

# Se parte de los datos originales, sin ningún nulo rellenado. Así ninguna mediana
# ni ningún otro valor se calcula con pedidos que después van a quedar en la prueba.
# Se leen en un objeto propio (datos_modelo) para no cambiar "pedidos", que usan las
# demás secciones del documento.
datos_modelo <- read.csv("datos/pedidos.csv", stringsAsFactors = FALSE, na.strings = "")


# -----------------------------------------------------------------------------
# 1. TARGET Y VARIABLES QUE NO USAN ESTADÍSTICAS DE LOS DATOS
# -----------------------------------------------------------------------------
# Todo lo de esta sección se puede hacer antes de partir, porque cada fila se
# transforma sola, sin mirar a las demás. No hay fuga de datos.

# Target: 1 = reseña negativa (1 o 2 estrellas), 0 = de 3 a 5. Como factor, con
# "1" como clase positiva (la que queremos detectar).
datos_modelo$resena_negativa <- factor(ifelse(datos_modelo$PUNTAJE_RESENA <= 2, 1, 0), levels = c(0, 1))

# Método del indicador (decisión de la parte de nulos): ENTREGADO marca los
# pedidos sin fecha de entrega, y un pedido que no llegó tampoco llegó a tiempo.
datos_modelo$ENTREGADO <- ifelse(is.na(datos_modelo$DIAS_ENTREGA), 0, 1)
datos_modelo$A_TIEMPO[is.na(datos_modelo$A_TIEMPO)] <- "N"

# Columnas que no entran al modelo:
# - ORDER_ID: es un identificador, no dice nada del pedido.
# - PUNTAJE_RESENA: de ahí sale el target; dejarla sería darle la respuesta al modelo.
# - ESTADO_PEDIDO: coincide con ENTREGADO en el 99,99 % de los pedidos y sus
#   niveles raros ("approved" 2 pedidos, "unavailable" 6) desestabilizan el modelo.
datos_modelo$ORDER_ID       <- NULL
datos_modelo$PUNTAJE_RESENA <- NULL
datos_modelo$ESTADO_PEDIDO  <- NULL

# Binarias S/N a 1/0
datos_modelo$FIN_DE_SEMANA <- ifelse(datos_modelo$FIN_DE_SEMANA == "S", 1, 0)
datos_modelo$A_TIEMPO      <- ifelse(datos_modelo$A_TIEMPO == "S", 1, 0)

# Mes y día de la semana son categorías, no cantidades: diciembre (12) no es "más"
# que enero (1). Se convierten en factores.
datos_modelo$MES        <- factor(datos_modelo$MES, levels = 1:12)
datos_modelo$DIA_SEMANA <- factor(datos_modelo$DIA_SEMANA, levels = 1:7)

# La hora tiene 24 valores; se agrupa en cuatro franjas del día.
datos_modelo$FRANJA_HORARIA <- cut(datos_modelo$HORA_COMPRA,
                              breaks = c(-1, 5, 11, 17, 23),
                              labels = c("Madrugada", "Mañana", "Tarde", "Noche"))
datos_modelo$HORA_COMPRA <- NULL


# -----------------------------------------------------------------------------
# 2. PARTICIÓN ESTRATIFICADA 80/20
# -----------------------------------------------------------------------------
# createDataPartition toma el 80 % de cada clase por separado, así el train y el
# test quedan con la misma proporción de reseñas negativas (14,2 %).
set.seed(123)
idx_train <- createDataPartition(datos_modelo$resena_negativa, p = 0.8, list = FALSE)

entrenamiento <- datos_modelo[idx_train, ]
prueba        <- datos_modelo[-idx_train, ]

resumen_conjunto <- function(nombre, df) {
  data.frame(Conjunto = nombre,
             Pedidos = nrow(df),
             Negativas = sum(df$resena_negativa == 1),
             Pct_negativas = round(mean(df$resena_negativa == 1) * 100, 1))
}
tabla_particion <- rbind(resumen_conjunto("Entrenamiento", entrenamiento),
                         resumen_conjunto("Prueba", prueba),
                         resumen_conjunto("Total", datos_modelo))
tabla_particion


# -----------------------------------------------------------------------------
# 3. IMPUTACIÓN CON LAS MEDIANAS DEL ENTRENAMIENTO
# -----------------------------------------------------------------------------
# Las medianas se calculan SOLO con el train y se usan para rellenar el train y
# el test. Si se calcularan con todos los datos, los pedidos de prueba influirían
# en el entrenamiento (fuga de datos).

mediana_entrega <- median(entrenamiento$DIAS_ENTREGA, na.rm = TRUE)
mediana_atraso  <- median(entrenamiento$DIAS_ATRASO,  na.rm = TRUE)

# Peso: mediana de su categoría en el train. Si la categoría no tiene peso en el
# train (o no aparece), se usa la mediana general del train.
mediana_peso_cat <- tapply(entrenamiento$PESO_TOTAL_G, entrenamiento$CATEGORIA,
                           median, na.rm = TRUE)
mediana_peso     <- median(entrenamiento$PESO_TOTAL_G, na.rm = TRUE)

nulos_antes <- c(Entrenamiento = sum(is.na(entrenamiento$DIAS_ENTREGA)),
                 Prueba        = sum(is.na(prueba$DIAS_ENTREGA)))
peso_antes  <- c(Entrenamiento = sum(is.na(entrenamiento$PESO_TOTAL_G)),
                 Prueba        = sum(is.na(prueba$PESO_TOTAL_G)))

imputar <- function(df) {
  df$DIAS_ENTREGA[is.na(df$DIAS_ENTREGA)] <- mediana_entrega
  df$DIAS_ATRASO[is.na(df$DIAS_ATRASO)]   <- mediana_atraso
  sin_peso <- is.na(df$PESO_TOTAL_G)
  peso_cat <- mediana_peso_cat[df$CATEGORIA[sin_peso]]
  peso_cat[is.na(peso_cat)] <- mediana_peso
  df$PESO_TOTAL_G[sin_peso] <- peso_cat
  df
}
entrenamiento <- imputar(entrenamiento)
prueba        <- imputar(prueba)

tabla_imputacion <- data.frame(
  Variable = c("DIAS_ENTREGA", "DIAS_ATRASO", "PESO_TOTAL_G"),
  Valor_train = c(paste(mediana_entrega, "días"), paste(mediana_atraso, "días"),
                  "Mediana de su categoría"),
  Rellenados_train = c(nulos_antes["Entrenamiento"], nulos_antes["Entrenamiento"],
                       peso_antes["Entrenamiento"]),
  Rellenados_prueba = c(nulos_antes["Prueba"], nulos_antes["Prueba"], peso_antes["Prueba"]),
  row.names = NULL
)
tabla_imputacion

# Comprobación: ya no deben quedar nulos
c(entrenamiento = sum(is.na(entrenamiento)), prueba = sum(is.na(prueba)))


# -----------------------------------------------------------------------------
# 4. CATEGORÍAS POCO FRECUENTES Y FACTORES
# -----------------------------------------------------------------------------
# CATEGORIA tiene 74 valores y randomForest acepta máximo 53 niveles por factor.
# Además, una categoría con muy pocos pedidos da coeficientes inestables en la
# logística. Los valores con menos del 1 % de los pedidos del train se agrupan en
# "otras". La lista de valores que se conservan sale SOLO del train; un valor del
# test que no esté en esa lista también pasa a "otras".
umbral <- 0.01
vars_cat <- c("CATEGORIA", "ESTADO_CLIENTE", "ESTADO_VENDEDOR")

niveles_train <- lapply(vars_cat, function(v) {
  frec <- prop.table(table(entrenamiento[[v]]))
  sort(names(frec)[frec >= umbral])
})
names(niveles_train) <- vars_cat

agrupar <- function(df) {
  for (v in vars_cat) {
    x <- df[[v]]
    x[!(x %in% niveles_train[[v]])] <- "otras"
    df[[v]] <- factor(x, levels = c(niveles_train[[v]], "otras"))
  }
  df
}

tabla_categorias <- data.frame(
  Variable = vars_cat,
  Valores_originales = sapply(vars_cat, function(v) length(unique(datos_modelo[[v]]))),
  Niveles_finales = sapply(vars_cat, function(v) length(niveles_train[[v]]) + 1),
  Pct_en_otras = sapply(vars_cat, function(v)
    round(mean(!(entrenamiento[[v]] %in% niveles_train[[v]])) * 100, 1)),
  row.names = NULL
)

entrenamiento <- agrupar(entrenamiento)
prueba        <- agrupar(prueba)
tabla_categorias

# Así quedan los datos para Random Forest: factores y números en su escala original
# (los árboles no necesitan escalado).
str(entrenamiento)


# -----------------------------------------------------------------------------
# 5. ESCALADO (solo para la regresión logística)
# -----------------------------------------------------------------------------
# a) Precio, flete y peso están muy sesgados: se les aplica log10(x + 1), la misma
#    transformación con la que se analizaron los outliers.
# b) Las numéricas se estandarizan (media 0, desviación 1) con la media y la
#    desviación del TRAIN, y esas mismas se aplican al test.
# Las binarias (0/1) y los factores no se escalan.
vars_log  <- c("PRECIO_TOTAL", "FLETE_TOTAL", "PESO_TOTAL_G")
vars_num  <- c("N_ITEMS", "N_VENDEDORES", "PRECIO_TOTAL", "FLETE_TOTAL",
               "PESO_TOTAL_G", "DIAS_ENTREGA", "DIAS_ATRASO")

entrenamiento_log <- entrenamiento
prueba_log        <- prueba
for (v in vars_log) {
  entrenamiento_log[[v]] <- log10(entrenamiento_log[[v]] + 1)
  prueba_log[[v]]        <- log10(prueba_log[[v]] + 1)
}

escalador <- preProcess(entrenamiento_log[, vars_num], method = c("center", "scale"))
entrenamiento_log[, vars_num] <- predict(escalador, entrenamiento_log[, vars_num])
prueba_log[, vars_num]        <- predict(escalador, prueba_log[, vars_num])

tabla_escalado <- data.frame(
  Variable = vars_num,
  Transformacion = ifelse(vars_num %in% vars_log, "log10(x + 1) + estandarizar", "estandarizar"),
  Media_train = round(escalador$mean[vars_num], 3),
  Desv_train  = round(escalador$std[vars_num], 3),
  row.names = NULL
)
tabla_escalado

# Comprobación: en el train las numéricas quedan con media 0 y desviación 1
round(sapply(entrenamiento_log[, vars_num], function(x) c(media = mean(x), desv = sd(x))), 2)

# Los factores no se convierten a mano en dummies: glm() crea una variable 0/1 por
# cada nivel (menos el de referencia) y randomForest usa los factores directamente.

