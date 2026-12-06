# =============================================================================
# Regresión logística regularizada (Katherine)
# Necesita: entrenamiento_log, prueba_log (script de Dylan: codificacion_particion.R)
# Crea: modelo_logistica       (modelo final entrenado con caret + glmnet)
#       mejor_logistica        (alpha y lambda elegidos)
#       tabla_pesos            (pesos por clase)
#       tabla_coeficientes     (coeficientes y odds ratios del modelo final)
#       auc_cv_logistica       (AUC promedio en la validación cruzada)
#       prob_logistica_prueba  (probabilidades en la prueba, para la evaluación de Dylan)
#       g_tuning_logistica, g_coeficientes
# Guarda: figuras/tuning_logistica.png, figuras/coeficientes_logistica.png
# =============================================================================

library(caret)
library(glmnet)
library(ggplot2)

dir.create("figuras", showWarnings = FALSE)

if (!exists("entrenamiento_log")) source("scripts/codificacion_particion.R")


# -----------------------------------------------------------------------------
# 1. PREPARAR EL TARGET
# -----------------------------------------------------------------------------
# caret necesita que las clases tengan nombres válidos en R ("0" y "1" no sirven
# cuando se piden probabilidades). Se usan "no_negativa" y "negativa".
# El orden importa: glmnet modela la probabilidad del SEGUNDO nivel, así que con
# "negativa" de segunda, los coeficientes se leen directamente como el efecto
# sobre el riesgo de reseña negativa.
# Se trabaja sobre copias para no cambiar los objetos de Dylan.
preparar_target <- function(df) {
  df$resena_negativa <- factor(ifelse(df$resena_negativa == "1", "negativa", "no_negativa"),
                               levels = c("no_negativa", "negativa"))
  df
}
train_rl <- preparar_target(entrenamiento_log)
test_rl  <- preparar_target(prueba_log)


# -----------------------------------------------------------------------------
# 2. PESOS POR CLASE (desbalance)
# -----------------------------------------------------------------------------
# Solo el 14,2 % de los pedidos son negativos. Sin pesos, el modelo aprende que
# decir siempre "no negativa" le da buen resultado. Con pesos, cada error en un
# pedido negativo cuenta más, de modo que las dos clases pesan lo mismo en total.
# Fórmula: peso de una clase = total de pedidos / (2 * pedidos de esa clase).
# Se calculan solo con el entrenamiento.
n_total <- nrow(train_rl)
n_neg   <- sum(train_rl$resena_negativa == "negativa")
n_noneg <- n_total - n_neg

peso_neg   <- n_total / (2 * n_neg)
peso_noneg <- n_total / (2 * n_noneg)

pesos <- ifelse(train_rl$resena_negativa == "negativa", peso_neg, peso_noneg)

tabla_pesos <- data.frame(
  Clase   = c("Reseña negativa", "No negativa"),
  Pedidos = c(n_neg, n_noneg),
  Peso    = round(c(peso_neg, peso_noneg), 2)
)
tabla_pesos


# -----------------------------------------------------------------------------
# 3. AJUSTE DE HIPERPARÁMETROS CON VALIDACIÓN CRUZADA
# -----------------------------------------------------------------------------
# glmnet tiene dos hiperparámetros:
# - alpha: tipo de regularización. 0 = Ridge (encoge todos los coeficientes),
#   1 = Lasso (puede dejar coeficientes en 0, o sea, elimina variables), y los
#   valores intermedios mezclan los dos (Elastic Net).
# - lambda: fuerza de la regularización. Más grande = coeficientes más pequeños.
#
# Se prueban todas las combinaciones con validación cruzada de 5 partes sobre el
# ENTRENAMIENTO. La prueba no se toca aquí. Se elige la combinación con mejor AUC
# (métrica "ROC" en caret), que no depende del umbral y funciona bien con desbalance.
control <- trainControl(
  method          = "cv",
  number          = 5,
  classProbs      = TRUE,
  summaryFunction = twoClassSummary
)

grid <- expand.grid(
  alpha  = c(0, 0.25, 0.5, 0.75, 1),
  lambda = 10^seq(-4, -1, length.out = 20)
)

set.seed(123)
modelo_logistica <- train(
  resena_negativa ~ .,
  data      = train_rl,
  method    = "glmnet",
  family    = "binomial",
  metric    = "ROC",
  trControl = control,
  tuneGrid  = grid,
  weights   = pesos
)

mejor_logistica <- modelo_logistica$bestTune
mejor_logistica

auc_cv_logistica <- max(modelo_logistica$results$ROC)
round(auc_cv_logistica, 3)

# Gráfico del ajuste: AUC de validación cruzada según lambda, una línea por alpha.
# Se marca el punto elegido y se rotulan las dos zonas (freno débil / fuerte)
# para que se pueda leer sin explicación aparte.
resultados_cv <- modelo_logistica$results
nombres_alpha <- c("0" = "0 (Ridge)", "0.25" = "0,25", "0.5" = "0,5",
                   "0.75" = "0,75", "1" = "1 (Lasso)")
resultados_cv$alpha <- factor(nombres_alpha[as.character(resultados_cv$alpha)],
                              levels = nombres_alpha)

punto_mejor <- resultados_cv[resultados_cv$lambda == mejor_logistica$lambda &
                               resultados_cv$alpha == nombres_alpha[as.character(mejor_logistica$alpha)], ]
etiqueta_mejor <- paste0("Elegido: alpha = ", format(mejor_logistica$alpha, decimal.mark = ","),
                         ", lambda = ", format(signif(mejor_logistica$lambda, 2), decimal.mark = ","),
                         "\nAUC = ", format(round(punto_mejor$ROC, 3), decimal.mark = ","))
y_min <- min(resultados_cv$ROC)
y_max <- max(resultados_cv$ROC)

g_tuning_logistica <- ggplot(resultados_cv, aes(x = lambda, y = ROC, color = alpha)) +
  geom_vline(xintercept = mejor_logistica$lambda, linetype = "dashed", color = "grey40") +
  geom_line(linewidth = 0.9) +
  geom_point(size = 1.4) +
  geom_point(data = punto_mejor, aes(x = lambda, y = ROC), inherit.aes = FALSE,
             shape = 21, size = 5, stroke = 1.3, color = "black", fill = NA) +
  # Etiqueta del punto elegido, debajo del círculo y unida con una flecha
  annotate("segment", x = mejor_logistica$lambda * 1.25, xend = mejor_logistica$lambda * 1.04,
           y = y_max - (y_max - y_min) * 0.22, yend = punto_mejor$ROC - (y_max - y_min) * 0.02,
           arrow = grid::arrow(length = grid::unit(0.2, "cm")), color = "black") +
  annotate("label", x = mejor_logistica$lambda * 1.25, y = y_max - (y_max - y_min) * 0.22,
           label = etiqueta_mejor, hjust = 0, vjust = 1, size = 3.4, label.size = 0.3,
           fill = "white") +
  # Rótulos de las dos zonas
  annotate("text", x = 1e-4, y = y_min, hjust = 0, vjust = 0, size = 3.4, color = "grey30",
           label = "← Freno débil: todas las combinaciones\npredicen casi igual (AUC cerca de 0,78)") +
  annotate("text", x = 0.055, y = y_min + (y_max - y_min) * 0.3, hjust = 1, size = 3.4,
           color = "grey30",
           label = "Freno fuerte: el modelo pierde\ninformación y empeora →") +
  scale_x_log10(labels = function(x) format(x, decimal.mark = ",", scientific = FALSE,
                                             drop0trailing = TRUE)) +
  scale_y_continuous(labels = function(x) format(x, decimal.mark = ",")) +
  labs(x = "lambda: fuerza de la regularización (escala log)",
       y = "AUC en validación cruzada\n(más alto = mejor)",
       color = "alpha\n(tipo de\nregularización)",
       title = "Elección de alpha y lambda para la regresión logística",
       subtitle = "100 combinaciones probadas con validación cruzada de 5 partes sobre el entrenamiento") +
  theme_minimal(base_size = 12) +
  theme(plot.title.position = "plot", panel.grid.minor = element_blank())
g_tuning_logistica

ggsave("figuras/tuning_logistica.png", g_tuning_logistica, width = 10, height = 5.5, dpi = 150)


# -----------------------------------------------------------------------------
# 4. COEFICIENTES (interpretación)
# -----------------------------------------------------------------------------
# Coeficientes del modelo final con el lambda elegido.
# - Coeficiente positivo: sube el riesgo de reseña negativa.
# - Odds ratio = exp(coeficiente): cuántas veces cambian las probabilidades.
#   En las numéricas (escaladas), es el efecto de subir 1 desviación estándar.
#   En los factores, es la comparación contra el nivel de referencia.
coefs <- as.matrix(coef(modelo_logistica$finalModel, s = mejor_logistica$lambda))

tabla_coeficientes <- data.frame(
  Variable    = rownames(coefs),
  Coeficiente = round(coefs[, 1], 3),
  Odds_ratio  = round(exp(coefs[, 1]), 2),
  row.names   = NULL
)
tabla_coeficientes <- tabla_coeficientes[tabla_coeficientes$Variable != "(Intercept)", ]

# Nombres legibles para la tabla y el gráfico. glmnet pega el nombre de la
# variable con el nivel (por ejemplo "CATEGORIAtelephony"); aquí se separan.
# Las numéricas están estandarizadas, por eso dicen "+1 desv." (una desviación
# estándar más). Los niveles de los factores se comparan contra el nivel de
# referencia (el primero): categoría "auto", estado "BA" / "MG", mes 1, día 1 y
# franja "Madrugada".
nombre_legible <- function(v) {
  fijos <- c(
    A_TIEMPO      = "Llegó a tiempo (sí)",
    ENTREGADO     = "Pedido entregado (sí)",
    FIN_DE_SEMANA = "Compra en fin de semana (sí)",
    DIAS_ENTREGA  = "Días de entrega (+1 desv.)",
    DIAS_ATRASO   = "Días de atraso (+1 desv.)",
    N_ITEMS       = "Productos en el pedido (+1 desv.)",
    N_VENDEDORES  = "Vendedores en el pedido (+1 desv.)",
    PRECIO_TOTAL  = "Precio (+1 desv.)",
    FLETE_TOTAL   = "Flete (+1 desv.)",
    PESO_TOTAL_G  = "Peso (+1 desv.)"
  )
  prefijos <- c(
    CATEGORIA       = "Categoría: ",
    ESTADO_CLIENTE  = "Estado del cliente: ",
    ESTADO_VENDEDOR = "Estado del vendedor: ",
    FRANJA_HORARIA  = "Franja horaria: ",
    DIA_SEMANA      = "Día de la semana: ",
    MES             = "Mes: "
  )
  sapply(v, function(x) {
    if (x %in% names(fijos)) return(fijos[[x]])
    for (pre in names(prefijos)) {
      if (startsWith(x, pre)) return(paste0(prefijos[[pre]], substring(x, nchar(pre) + 1)))
    }
    x
  }, USE.NAMES = FALSE)
}
tabla_coeficientes$Descripcion <- nombre_legible(tabla_coeficientes$Variable)

# Cuántas variables dejó en 0 la regularización
n_coef_total <- nrow(tabla_coeficientes)
n_coef_cero  <- sum(tabla_coeficientes$Coeficiente == 0)
c(total = n_coef_total, en_cero = n_coef_cero)

tabla_coeficientes <- tabla_coeficientes[order(-abs(tabla_coeficientes$Coeficiente)), ]
head(tabla_coeficientes, 15)

# Gráfico de los 12 efectos más fuertes, en odds ratio.
# El odds ratio se lee directo: "multiplica las probabilidades de reseña negativa
# por X". La línea en 1 es "sin efecto". El eje es logarítmico para que bajar a la
# mitad (×0,5) y subir al doble (×2) se vean igual de lejos del 1.
top_coef <- head(tabla_coeficientes[tabla_coeficientes$Coeficiente != 0, ], 12)
top_coef$Efecto <- ifelse(top_coef$Coeficiente > 0, "Sube el riesgo", "Baja el riesgo")
top_coef$Descripcion <- factor(top_coef$Descripcion, levels = rev(top_coef$Descripcion))
top_coef$Etiqueta <- paste0("×", format(top_coef$Odds_ratio, decimal.mark = ",", nsmall = 2))

g_coeficientes <- ggplot(top_coef, aes(x = Odds_ratio, y = Descripcion, color = Efecto)) +
  geom_vline(xintercept = 1, color = "grey40", linetype = "dashed") +
  geom_segment(aes(x = 1, xend = Odds_ratio, yend = Descripcion), linewidth = 1.2) +
  geom_point(size = 3) +
  geom_text(aes(label = Etiqueta,
                hjust = ifelse(Odds_ratio > 1, -0.3, 1.3)),
            size = 3.4, show.legend = FALSE) +
  scale_x_log10(breaks = c(0.1, 0.25, 0.5, 1, 1.5, 2),
                labels = function(x) format(x, decimal.mark = ",", drop0trailing = TRUE),
                expand = expansion(mult = c(0.12, 0.12))) +
  scale_color_manual(values = c("Sube el riesgo" = "#B2182B", "Baja el riesgo" = "#2166AC")) +
  labs(x = "Odds ratio (escala log): cuánto se multiplica el riesgo de reseña negativa",
       y = NULL, color = NULL,
       title = "Qué sube y qué baja el riesgo de reseña negativa",
       subtitle = "Los 12 efectos más fuertes de la regresión logística. La línea punteada (×1) es \"sin efecto\".") +
  theme_minimal(base_size = 12) +
  theme(legend.position = "top",
        plot.title.position = "plot",
        panel.grid.minor = element_blank(),
        panel.grid.major.y = element_blank(),
        axis.text.y = element_text(size = 11))
g_coeficientes

ggsave("figuras/coeficientes_logistica.png", g_coeficientes, width = 10, height = 6, dpi = 150)


# -----------------------------------------------------------------------------
# 5. PROBABILIDADES EN LA PRUEBA (para la evaluación de Dylan)
# -----------------------------------------------------------------------------
# Aquí solo se calculan las probabilidades. La matriz de confusión, la curva ROC
# y la comparación con Random Forest se hacen en la sección de evaluación.
# Como el modelo se entrenó con pesos balanceados, el umbral de 0,5 es un punto
# de partida razonable. Si se quiere ajustar, se elige con el entrenamiento,
# nunca con la prueba.
prob_logistica_prueba <- predict(modelo_logistica, newdata = test_rl, type = "prob")[, "negativa"]
summary(prob_logistica_prueba)
