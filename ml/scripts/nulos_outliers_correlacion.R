# =============================================================================
# Nulos, outliers y correlación (Katherine)
# Necesita: pedidos (script de extracción)
# Crea: pedidos (con ENTREGADO y A_TIEMPO completo; los días y el peso quedan con
#       sus NA), tabla_nulos, tabla_outliers, matriz_cor, tabla_vif, g_boxplots,
#       g_correlacion
# Importante: aquí NO se rellena con medianas. Ese relleno usa estadísticas de los
# datos y se hace en el script de Dylan, después de partir, con las medianas del
# entrenamiento. Hacerlo aquí, antes de la partición, sería fuga de datos.
# Guarda: figuras/boxplots_outliers.png, figuras/mapa_calor_correlacion.png
# =============================================================================

library(ggplot2)

dir.create("figuras", showWarnings = FALSE)

# Siempre se parte de los datos originales. Si se usara el "pedidos" que ya está en
# memoria, al correr el script dos veces los nulos ya estarían llenos y la columna
# ENTREGADO quedaría toda en 1.
source("scripts/extraccion_estructura.R")

# Target (lo define Josué; se crea aquí también por si su script aún no existe)
if (is.null(pedidos$resena_negativa)) {
  pedidos$resena_negativa <- ifelse(pedidos$PUNTAJE_RESENA <= 2, 1, 0)
}


# -----------------------------------------------------------------------------
# 1. NULOS
# -----------------------------------------------------------------------------

# Los campos vacíos del CSV se leen como NA (na.strings = "" en la extracción).
tabla_nulos <- data.frame(
  Columna = names(pedidos),
  Nulos = sapply(pedidos, function(x) sum(is.na(x))),
  row.names = NULL
)
tabla_nulos$Porcentaje <- round(tabla_nulos$Nulos / nrow(pedidos) * 100, 2)
tabla_nulos <- tabla_nulos[tabla_nulos$Nulos > 0, ]
tabla_nulos

# Los nulos de DIAS_ENTREGA, DIAS_ATRASO y A_TIEMPO son los mismos 2087 pedidos:
# los que no tienen fecha de entrega (cancelados, facturados, en proceso, enviados
# que no llegaron, etc.). Hay 8 marcados como "delivered" pero sin fecha, y 6
# cancelados que sí tienen fecha. Son tan pocos que se toma la fecha como criterio.
no_entregado <- is.na(pedidos$DIAS_ENTREGA)
table(pedidos$ESTADO_PEDIDO[no_entregado])

# ¿Qué tan negativas son sus reseñas comparadas con las de los entregados?
tasa_neg_no_entregados <- mean(pedidos$resena_negativa[no_entregado])
tasa_neg_entregados    <- mean(pedidos$resena_negativa[!no_entregado])
round(c(no_entregados = tasa_neg_no_entregados, entregados = tasa_neg_entregados) * 100, 1)

# --- Tratamiento ---

# a) Pedidos no entregados: NO se eliminan. Cerca del 78 % tiene reseña negativa,
#    así que borrarlos le quitaría al modelo un grupo clave.
#    Para ellos los días de entrega no "faltan": no aplican, porque el pedido nunca
#    llegó. Por eso se usa el método del indicador: la columna ENTREGADO marca el
#    caso. Esto no usa estadísticas de los datos (cada fila se marca sola), así que
#    no genera fuga y se puede hacer antes de partir.
pedidos$ENTREGADO <- ifelse(no_entregado, 0, 1)

# Un pedido que no llegó tampoco llegó a tiempo (tampoco usa estadísticas)
pedidos$A_TIEMPO[is.na(pedidos$A_TIEMPO)] <- "N"

# b) DIAS_ENTREGA, DIAS_ATRASO y PESO_TOTAL_G se dejan con sus NA. El relleno con
#    medianas (días: mediana del entrenamiento; peso: mediana de su categoría en el
#    entrenamiento) se hace en el script de Dylan, después de la partición.

# Nulos que quedan para la sección de Dylan
colSums(is.na(pedidos))[colSums(is.na(pedidos)) > 0]


# -----------------------------------------------------------------------------
# 2. OUTLIERS (boxplots e IQR)
# -----------------------------------------------------------------------------

# Se analizan solo los pedidos entregados, para que los días imputados no
# afecten el resultado.
entregados <- pedidos[pedidos$ENTREGADO == 1, ]

# Precio, flete y peso tienen una distribución muy sesgada: casi todos los pedidos
# son baratos y livianos, y unos pocos son muy grandes. Si se aplica el IQR en la
# escala original, toda la cola derecha sale como "outlier" (8 % a 14 %), aunque
# sean pedidos normales. Por eso en esas tres el IQR se calcula sobre log10(x + 1),
# que es también la escala de los boxplots. Los límites se devuelven a la escala
# original para que se puedan leer.
vars_log    <- c("PRECIO_TOTAL", "FLETE_TOTAL", "PESO_TOTAL_G")
vars_dias   <- c("DIAS_ENTREGA", "DIAS_ATRASO")
vars_outlier <- c(vars_log, vars_dias)

tabla_outliers <- do.call(rbind, lapply(vars_outlier, function(v) {
  usa_log <- v %in% vars_log
  x <- entregados[[v]]
  if (usa_log) x <- log10(x + 1)
  q1 <- quantile(x, 0.25, na.rm = TRUE)
  q3 <- quantile(x, 0.75, na.rm = TRUE)
  iqr <- q3 - q1
  lim_inf <- q1 - 1.5 * iqr
  lim_sup <- q3 + 1.5 * iqr
  # Los 22 pedidos sin peso no cuentan como outlier en PESO_TOTAL_G
  out_inf <- !is.na(x) & x < lim_inf
  out_sup <- !is.na(x) & x > lim_sup
  if (usa_log) {
    lim_inf <- 10^lim_inf - 1
    lim_sup <- 10^lim_sup - 1
  }
  data.frame(
    Variable   = v,
    Escala     = ifelse(usa_log, "log10", "original"),
    Lim_inf    = round(lim_inf, 1),
    Lim_sup    = round(lim_sup, 1),
    Out_inf    = sum(out_inf),
    Out_sup    = sum(out_sup),
    Porcentaje = round(sum(out_inf | out_sup) / sum(!is.na(x)) * 100, 1),
    # Tasa de reseñas negativas en los outliers altos (pedidos más caros,
    # más pesados, que más tardaron o más atrasados)
    Pct_neg_sup = round(mean(entregados$resena_negativa[out_sup]) * 100, 1),
    row.names = NULL
  )
}))
tabla_outliers

# Referencia: tasa de reseñas negativas de los pedidos entregados
tasa_neg_entregados

# N_ITEMS no se analiza con IQR: el 90 % de los pedidos tiene un solo producto
# (Q1 = Q3 = 1), así que cualquier pedido con 2 o más saldría como outlier.
pct_un_item <- round(mean(pedidos$N_ITEMS == 1) * 100, 1)
pct_un_item

# Boxplots, en la misma escala que el IQR de la tabla (log10 en precio, flete y peso).
vars_box <- vars_outlier

datos_box <- do.call(rbind, lapply(vars_box, function(v) {
  x <- entregados[[v]]
  etiqueta <- v
  if (v %in% vars_log) {
    x <- log10(x + 1)
    etiqueta <- paste0(v, " (log10)")
  }
  data.frame(Variable = etiqueta, Valor = x[!is.na(x)])
}))
datos_box$Variable <- factor(datos_box$Variable, levels = unique(datos_box$Variable))

g_boxplots <- ggplot(datos_box, aes(x = "", y = Valor)) +
  geom_boxplot(fill = "#4C78A8", alpha = 0.6, outlier.alpha = 0.15, outlier.size = 0.6) +
  facet_wrap(~ Variable, scales = "free_y", nrow = 1) +
  labs(x = NULL, y = NULL, title = "Distribución y outliers de las variables numéricas") +
  theme_minimal()
g_boxplots

ggsave("figuras/boxplots_outliers.png", g_boxplots, width = 11, height = 4.5, dpi = 150)

# Revisión de valores imposibles (errores de carga): todos deben dar 0
c(precio_cero      = sum(pedidos$PRECIO_TOTAL <= 0),
  peso_cero        = sum(pedidos$PESO_TOTAL_G <= 0, na.rm = TRUE),
  dias_negativos   = sum(entregados$DIAS_ENTREGA < 0),
  atraso_imposible = sum(entregados$DIAS_ATRASO > entregados$DIAS_ENTREGA))

# El flete en 0 sí existe, pero es real: son envíos gratis.
sum(pedidos$FLETE_TOTAL == 0)

# --- Tratamiento ---
# Los outliers NO se eliminan:
# - Son valores reales, no errores: no hay precios ni pesos en 0, días negativos
#   ni atrasos mayores que el tiempo de entrega.
# - Los outliers altos de entrega y atraso son justo los pedidos con más reseñas
#   negativas. Quitarlos le quitaría al modelo la señal principal.
# - Random Forest no se afecta por outliers. Para la regresión logística se
#   recomienda aplicar log10(x + 1) a precio, flete y peso en el escalado, la misma
#   transformación con la que se analizaron aquí.


# -----------------------------------------------------------------------------
# 3. CORRELACIÓN (matriz y mapa de calor)
# -----------------------------------------------------------------------------

# Se usa Spearman y no Pearson: precio, flete, peso y días están muy sesgados y
# tienen muchos valores extremos, y Pearson se deja arrastrar por esos extremos.
# Spearman trabaja con el orden de los valores, así que mide la relación sin que
# unos pocos pedidos enormes la distorsionen.
# Se calcula solo con los pedidos entregados, porque en los no entregados los días
# son imputados y crearían una relación artificial. La relación de ENTREGADO con
# el target ya se mostró en la parte de nulos (77,5 % contra 12,8 %).
vars_cor <- c("N_ITEMS", "N_VENDEDORES", "PRECIO_TOTAL", "FLETE_TOTAL",
              "PESO_TOTAL_G", "DIAS_ENTREGA", "DIAS_ATRASO", "HORA_COMPRA",
              "resena_negativa")

# Los 22 pedidos sin peso se omiten solo en los pares donde falta el dato.
matriz_cor <- round(cor(entregados[, vars_cor], method = "spearman",
                        use = "pairwise.complete.obs"), 2)
matriz_cor

# Correlación de cada variable con el target, de mayor a menor
sort(matriz_cor[, "resena_negativa"], decreasing = TRUE)

datos_cor <- as.data.frame(as.table(matriz_cor))
names(datos_cor) <- c("Var1", "Var2", "Correlacion")

g_correlacion <- ggplot(datos_cor, aes(Var1, Var2, fill = Correlacion)) +
  geom_tile(color = "white") +
  geom_text(aes(label = format(Correlacion, decimal.mark = ",")), size = 3) +
  # La leyenda se muestra como cuadros de color (guide = "legend") y no como barra
  # continua: la barra continua (colourbar) falla en algunas instalaciones de
  # ggplot2 4.0 con el error "no applicable method for `@` applied to NULL".
  scale_fill_gradient2(low = "#B2182B", mid = "white", high = "#2166AC",
                       midpoint = 0, limits = c(-1, 1),
                       breaks = c(1, 0.5, 0, -0.5, -1),
                       labels = function(x) format(x, decimal.mark = ","),
                       guide = guide_legend(override.aes = list(colour = "grey60"))) +
  labs(x = NULL, y = NULL, fill = "Correlación",
       title = "Mapa de calor de correlación (Spearman, pedidos entregados)") +
  theme_minimal() +
  theme(axis.text.x = element_text(angle = 45, hjust = 1))
g_correlacion

ggsave("figuras/mapa_calor_correlacion.png", g_correlacion, width = 8, height = 7, dpi = 150)


# -----------------------------------------------------------------------------
# 4. MULTICOLINEALIDAD: VIF (factor de inflación de la varianza)
# -----------------------------------------------------------------------------
# Cada predictor se explica con los demás. VIF = 1 / (1 - R²).
# Menos de 5 se considera aceptable. Se usan todos los pedidos e incluye ENTREGADO,
# porque así es como van a entrar los datos al modelo.
#
# El VIF necesita datos completos. Se calcula sobre una COPIA (datos_vif) rellenada
# con medianas solo para este diagnóstico. Esa copia no alimenta al modelo, así que
# no es fuga: "pedidos" sigue sin rellenar.
datos_vif <- pedidos
datos_vif$DIAS_ENTREGA[is.na(datos_vif$DIAS_ENTREGA)] <- median(datos_vif$DIAS_ENTREGA, na.rm = TRUE)
datos_vif$DIAS_ATRASO[is.na(datos_vif$DIAS_ATRASO)]   <- median(datos_vif$DIAS_ATRASO,  na.rm = TRUE)
datos_vif$PESO_TOTAL_G[is.na(datos_vif$PESO_TOTAL_G)] <- median(datos_vif$PESO_TOTAL_G, na.rm = TRUE)

predictores <- c("N_ITEMS", "N_VENDEDORES", "PRECIO_TOTAL", "FLETE_TOTAL",
                 "PESO_TOTAL_G", "DIAS_ENTREGA", "DIAS_ATRASO", "HORA_COMPRA",
                 "ENTREGADO")

tabla_vif <- data.frame(
  Variable = predictores,
  VIF = sapply(predictores, function(v) {
    r2 <- summary(lm(reformulate(setdiff(predictores, v), v), data = datos_vif))$r.squared
    round(1 / (1 - r2), 2)
  }),
  row.names = NULL
)
tabla_vif <- tabla_vif[order(-tabla_vif$VIF), ]
tabla_vif
