# =============================================================================
# Random Forest (Josué)
# Necesita: entrenamiento, prueba (script de Dylan: codificacion_particion.R)
# Crea: resultados_rf_cv      (AUC de cada combinación en la validación cruzada)
#       mejor_rf               (mtry y min.node.size elegidos)
#       auc_cv_rf              (AUC promedio en la validación cruzada)
#       n_arboles_rf           (árboles del bosque)
#       tabla_importancia      (importancia de cada variable, como caída del AUC)
#       prob_rf_prueba         (probabilidades en la prueba, para la evaluación de Dylan)
#       g_tuning_rf, g_importancia
# Guarda: resultados/rf.rds, figuras/tuning_rf.png, figuras/importancia_rf.png
#
# Entrenar tarda unos 40 min. Si existe resultados/rf.rds, se carga y no se
# entrena. Para volver a entrenar, borrar ese archivo.
# =============================================================================

library(caret)
library(ranger)
library(ggplot2)

dir.create("figuras", showWarnings = FALSE)
dir.create("resultados", showWarnings = FALSE)

if (!exists("entrenamiento")) source("scripts/codificacion_particion.R")


# -----------------------------------------------------------------------------
# 1. DATOS Y TARGET
# -----------------------------------------------------------------------------
# Se usan los conjuntos SIN escalar: un árbol solo pregunta "¿mayor o menor que X?",
# así que la escala no le cambia nada. Los factores entran tal cual, sin dummies.
# El target se nombra igual que en la logística ("no_negativa" / "negativa").
preparar_rf <- function(df) {
  df$resena_negativa <- factor(ifelse(df$resena_negativa == "1", "negativa", "no_negativa"),
                               levels = c("no_negativa", "negativa"))
  df
}
train_rf <- preparar_rf(entrenamiento)
test_rf  <- preparar_rf(prueba)

predictoras <- setdiff(names(train_rf), "resena_negativa")
x_train <- train_rf[, predictoras]
y_train <- train_rf$resena_negativa


# -----------------------------------------------------------------------------
# 2. PESOS POR CLASE (el mismo método que la logística)
# -----------------------------------------------------------------------------
# Peso de una clase = total de pedidos / (2 * pedidos de esa clase), con el train.
n_total_rf <- nrow(train_rf)
n_neg_rf   <- sum(y_train == "negativa")
peso_neg_rf   <- n_total_rf / (2 * n_neg_rf)
peso_noneg_rf <- n_total_rf / (2 * (n_total_rf - n_neg_rf))
pesos_rf <- ifelse(y_train == "negativa", peso_neg_rf, peso_noneg_rf)


archivo_rf <- "resultados/rf.rds"

if (file.exists(archivo_rf)) {
  rf <- readRDS(archivo_rf)
} else {
  # Si el modelo ya está en memoria (de una corrida anterior), no se reentrena.
  if (!exists("modelo_rf_final")) {

  # ---------------------------------------------------------------------------
  # 3. AJUSTE DE HIPERPARÁMETROS CON VALIDACIÓN CRUZADA
  # ---------------------------------------------------------------------------
  # - mtry: cuántas variables, escogidas al azar, puede mirar cada corte.
  # - min.node.size: cuántos pedidos como mínimo debe tener una hoja.
  # CV de 5 partes sobre el ENTRENAMIENTO, se elige el mejor AUC. La prueba no se toca.
  control_rf <- trainControl(
    method          = "cv",
    number          = 5,
    classProbs      = TRUE,
    summaryFunction = twoClassSummary
  )

  grid_rf <- expand.grid(
    mtry          = c(2, 4, 6, 8),
    splitrule     = "gini",
    min.node.size = c(10, 50, 200, 500, 1000)
  )

  set.seed(123)
  modelo_rf <- train(
    x         = x_train,
    y         = y_train,
    method    = "ranger",
    metric    = "ROC",
    trControl = control_rf,
    tuneGrid  = grid_rf,
    weights   = pesos_rf,
    num.trees = 300,
    # Ordena los niveles de cada factor según su tasa de negativas para poder cortarlos.
    respect.unordered.factors = "order"
  )

  # ---------------------------------------------------------------------------
  # 4. MODELO FINAL
  # ---------------------------------------------------------------------------
  set.seed(123)
  modelo_rf_final <- ranger(
    x             = x_train,
    y             = y_train,
    num.trees     = 300,
    mtry          = modelo_rf$bestTune$mtry,
    min.node.size = modelo_rf$bestTune$min.node.size,
    splitrule     = "gini",
    case.weights  = pesos_rf,
    probability   = TRUE,
    respect.unordered.factors = "order"
  )
  }

  # ---------------------------------------------------------------------------
  # 5. IMPORTANCIA: CAÍDA DEL AUC AL DESORDENAR CADA VARIABLE
  # ---------------------------------------------------------------------------
  # No se usa la importancia de ranger: la mide con el Brier, que castiga las
  # probabilidades infladas por los pesos y da valores negativos engañosos.
  # Aquí se mide con el AUC, la misma métrica de todo el modelo, en la prueba.
  # Esto no elige nada del modelo, solo lo describe.
  auc_simple <- function(p, y) {
    r  <- rank(p)
    n1 <- sum(y)
    n0 <- length(y) - n1
    (sum(r[y == 1]) - n1 * (n1 + 1) / 2) / (n1 * n0)
  }
  predecir_rf <- function(datos) {
    predict(modelo_rf_final, data = datos)$predictions[, "negativa"]
  }

  y_prueba <- as.integer(test_rf$resena_negativa == "negativa")
  prob_prueba <- predecir_rf(test_rf[, predictoras])
  auc_base <- auc_simple(prob_prueba, y_prueba)

  set.seed(123)
  caida_auc <- sapply(predictoras, function(v) {
    mean(replicate(5, {
      d <- test_rf[, predictoras]
      d[[v]] <- sample(d[[v]])
      auc_base - auc_simple(predecir_rf(d), y_prueba)
    }))
  })

  rf <- list(
    resultados_cv = modelo_rf$results,
    mejor         = modelo_rf$bestTune,
    n_arboles     = modelo_rf_final$num.trees,
    caida_auc     = caida_auc,
    prob_prueba   = prob_prueba
  )
  saveRDS(rf, archivo_rf)
}

resultados_rf_cv <- rf$resultados_cv
mejor_rf         <- rf$mejor
auc_cv_rf        <- max(resultados_rf_cv$ROC)
n_arboles_rf     <- rf$n_arboles
prob_rf_prueba   <- rf$prob_prueba
mejor_rf
round(auc_cv_rf, 3)


# -----------------------------------------------------------------------------
# GRÁFICO DEL AJUSTE
# -----------------------------------------------------------------------------
datos_tuning <- resultados_rf_cv
datos_tuning$min.node.size <- factor(datos_tuning$min.node.size)
punto_mejor_rf <- datos_tuning[datos_tuning$mtry == mejor_rf$mtry &
                                 datos_tuning$min.node.size == mejor_rf$min.node.size, ]

g_tuning_rf <- ggplot(datos_tuning, aes(x = mtry, y = ROC, color = min.node.size)) +
  geom_line(linewidth = 0.9) +
  geom_point(size = 2) +
  geom_point(data = punto_mejor_rf, aes(x = mtry, y = ROC), inherit.aes = FALSE,
             shape = 21, size = 5, stroke = 1.3, color = "black", fill = NA) +
  scale_x_continuous(breaks = unique(datos_tuning$mtry)) +
  scale_y_continuous(labels = function(x) format(x, decimal.mark = ",")) +
  labs(x = "mtry: variables que puede mirar cada corte",
       y = "AUC en validación cruzada\n(más alto = mejor)",
       color = "min.node.size\n(pedidos mínimos\npor hoja)",
       title = "Elección de mtry y min.node.size para el Random Forest",
       subtitle = paste0(nrow(datos_tuning), " combinaciones probadas con validación cruzada de 5 partes ",
                         "sobre el entrenamiento. El círculo es la elegida.")) +
  theme_minimal(base_size = 12) +
  theme(plot.title.position = "plot", panel.grid.minor = element_blank())
g_tuning_rf

ggsave("figuras/tuning_rf.png", g_tuning_rf, width = 10, height = 5.5, dpi = 150)


# -----------------------------------------------------------------------------
# TABLA Y GRÁFICO DE IMPORTANCIA
# -----------------------------------------------------------------------------
nombres_rf <- c(
  A_TIEMPO        = "Llegó a tiempo",
  ENTREGADO       = "Pedido entregado",
  FIN_DE_SEMANA   = "Compra en fin de semana",
  DIAS_ENTREGA    = "Días de entrega",
  DIAS_ATRASO     = "Días de atraso",
  N_ITEMS         = "Productos en el pedido",
  N_VENDEDORES    = "Vendedores en el pedido",
  PRECIO_TOTAL    = "Precio",
  FLETE_TOTAL     = "Flete",
  PESO_TOTAL_G    = "Peso",
  CATEGORIA       = "Categoría del producto",
  ESTADO_CLIENTE  = "Estado del cliente",
  ESTADO_VENDEDOR = "Estado del vendedor",
  FRANJA_HORARIA  = "Franja horaria de la compra",
  DIA_SEMANA      = "Día de la semana",
  MES             = "Mes"
)

tabla_importancia <- data.frame(
  Variable    = names(rf$caida_auc),
  Descripcion = unname(nombres_rf[names(rf$caida_auc)]),
  Caida_AUC   = unname(rf$caida_auc),
  row.names   = NULL
)
tabla_importancia <- tabla_importancia[order(-tabla_importancia$Caida_AUC), ]
tabla_importancia

# Una caída negativa es ruido (desordenar no empeora): se dibuja como 0.
datos_imp <- tabla_importancia
datos_imp$Caida_graf  <- pmax(datos_imp$Caida_AUC, 0)
datos_imp$Descripcion <- factor(datos_imp$Descripcion, levels = rev(datos_imp$Descripcion))

g_importancia <- ggplot(datos_imp, aes(x = Caida_graf, y = Descripcion)) +
  geom_col(fill = "#2166AC", width = 0.7) +
  geom_text(aes(label = format(round(Caida_graf, 3), nsmall = 3, decimal.mark = ",")),
            hjust = -0.15, size = 3.4) +
  scale_x_continuous(expand = expansion(mult = c(0, 0.12)),
                     labels = function(x) format(x, decimal.mark = ",")) +
  labs(x = "Caída del AUC al desordenar la variable", y = NULL,
       title = "Qué variables usa más el Random Forest para detectar una reseña negativa",
       subtitle = "Cuánto baja el AUC en la prueba si se desordena cada variable (promedio de 5 veces)") +
  theme_minimal(base_size = 12) +
  theme(plot.title.position = "plot",
        panel.grid.minor = element_blank(),
        panel.grid.major.y = element_blank(),
        axis.text.y = element_text(size = 11))
g_importancia

ggsave("figuras/importancia_rf.png", g_importancia, width = 10, height = 6, dpi = 150)


# -----------------------------------------------------------------------------
# PROBABILIDADES EN LA PRUEBA (para la evaluación de Dylan)
# -----------------------------------------------------------------------------
# La matriz de confusión, la curva ROC y la comparación se hacen en la evaluación.
summary(prob_rf_prueba)
