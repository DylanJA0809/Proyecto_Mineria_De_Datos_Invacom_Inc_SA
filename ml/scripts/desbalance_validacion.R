# =============================================================================
# Desbalance y validación cruzada (Karol)
# Necesita: train_rl, mejor_logistica, pesos     (script regresion_logistica.R)
#           train_rf, mejor_rf, pesos_rf, n_arboles_rf (script random_forest.R)
# Crea: tabla_cv            (pesos vs. submuestreo y train vs. validación, por modelo)
#       estrategia_elegida  (estrategia elegida para cada modelo)
#       tabla_umbrales      (umbral con mayor F2 y con mayor F1, por modelo)
#       umbrales_elegidos   (solo los de mayor F2)
#       umbral_logistica, umbral_rf  (para la evaluación de Dylan)
#       curvas_umbral, folds_cv
#       g_sobreajuste, g_umbral
# Guarda: resultados/desbalance.rds, figuras/sobreajuste.png, figuras/umbral.png
#
# Tarda unos minutos. Si existe resultados/desbalance.rds, se carga y no se
# vuelve a entrenar. Para volver a correr todo, borrar ese archivo.
# =============================================================================

library(caret)
library(glmnet)
library(ranger)
library(ggplot2)

dir.create("figuras", showWarnings = FALSE)
dir.create("resultados", showWarnings = FALSE)

if (!exists("mejor_logistica")) source("scripts/regresion_logistica.R")
if (!exists("mejor_rf"))        source("scripts/random_forest.R")


# -----------------------------------------------------------------------------
# 0. FUNCIONES DE APOYO
# -----------------------------------------------------------------------------

# AUC por rangos (lo mismo que calcula pROC, sin depender de él)
auc_rango <- function(p, y) {
  y  <- as.integer(y)
  r  <- rank(p)
  n1 <- sum(y)
  n0 <- length(y) - n1
  (sum(r[y == 1]) - n1 * (n1 + 1) / 2) / (n1 * n0)
}

# Recall, precisión, F1 y F2 para un umbral.
# F1 trata igual el recall y la precisión. F2 le da el doble de peso al recall.
metricas_umbral <- function(p, y, umbral) {
  y   <- as.integer(y)
  pred <- p >= umbral
  vp  <- sum(pred & y == 1)
  recall    <- vp / sum(y == 1)
  precision <- ifelse(sum(pred) == 0, NA, vp / sum(pred))
  f_beta <- function(b) ifelse(is.na(precision) | (precision + recall) == 0, NA,
                               (1 + b^2) * precision * recall / (b^2 * precision + recall))
  c(Recall = recall, Precision = precision, F1 = f_beta(1), F2 = f_beta(2),
    Alertas = sum(pred))
}

# Entrena un modelo con sus hiperparámetros ya elegidos, con pesos o con
# submuestreo, y devuelve una función para predecir la probabilidad de "negativa".
ajustar_modelo <- function(modelo, estrategia, filas) {
  if (modelo == "Regresión logística") {
    x <- x_logistica[filas, , drop = FALSE]
    y <- train_rl$resena_negativa[filas]
    w <- pesos[filas]
  } else {
    x <- train_rf[filas, predictoras_rf]
    y <- train_rf$resena_negativa[filas]
    w <- pesos_rf[filas]
  }
  if (estrategia == "Submuestreo") {
    set.seed(123)
    sub <- downSample(x = as.data.frame(x), y = y, yname = "clase")
    y <- sub$clase
    x <- sub[, setdiff(names(sub), "clase"), drop = FALSE]
    if (modelo == "Regresión logística") x <- as.matrix(x)
    w <- NULL
  }
  if (modelo == "Regresión logística") {
    m <- glmnet(x, y, family = "binomial", alpha = mejor_logistica$alpha, weights = w)
    list(x = x, y = y,
         predecir = function(nx) as.numeric(predict(m, as.matrix(nx), s = mejor_logistica$lambda,
                                                    type = "response")))
  } else {
    m <- ranger(x = x, y = y, num.trees = n_arboles_rf, mtry = mejor_rf$mtry,
                min.node.size = mejor_rf$min.node.size, splitrule = "gini",
                case.weights = w, probability = TRUE,
                respect.unordered.factors = "order", seed = 123)
    list(x = x, y = y,
         predecir = function(nx) predict(m, data = nx)$predictions[, "negativa"])
  }
}


# -----------------------------------------------------------------------------
# 1. LAS MISMAS 5 PARTES PARA TODO
# -----------------------------------------------------------------------------
# train_rl (logística) y train_rf (Random Forest) tienen los mismos pedidos en el
# mismo orden; solo cambia la escala. Se arman las 5 partes una sola vez y se usan
# en los dos modelos y en las dos estrategias, para que la comparación sea justa.
stopifnot(identical(train_rl$resena_negativa, train_rf$resena_negativa))

set.seed(123)
folds_cv <- createFolds(train_rl$resena_negativa, k = 5, returnTrain = TRUE)

y_neg <- train_rl$resena_negativa == "negativa"

# Matriz de la logística (variables dummy), igual a la que arma caret con la fórmula
x_logistica  <- model.matrix(resena_negativa ~ ., data = train_rl)[, -1]
predictoras_rf <- setdiff(names(train_rf), "resena_negativa")

configuraciones <- expand.grid(
  Modelo     = c("Regresión logística", "Random Forest"),
  Estrategia = c("Pesos por clase", "Submuestreo"),
  stringsAsFactors = FALSE
)

archivo_cv <- "resultados/desbalance.rds"

if (file.exists(archivo_cv)) {
  cv <- readRDS(archivo_cv)
} else {

  # ---------------------------------------------------------------------------
  # 2. VALIDACIÓN CRUZADA CON CARET: PESOS CONTRA SUBMUESTREO
  # ---------------------------------------------------------------------------
  # - Pesos por clase: se usan todos los pedidos y un error en una negativa
  #   cuenta unas 6 veces más.
  # - Submuestreo (sampling = "down"): en cada parte, caret descarta al azar
  #   pedidos no negativos hasta que queden tantos como negativos (50/50).
  #   Se hace DENTRO de cada parte, solo con los datos de entrenamiento de esa
  #   parte, así que la validación conserva la proporción real (sin fuga).
  # Cada modelo usa los hiperparámetros que ya se eligieron en su sección.
  correr_caret <- function(modelo, estrategia) {
    control <- trainControl(
      method          = "cv",
      number          = 5,
      index           = folds_cv,
      classProbs      = TRUE,
      summaryFunction = twoClassSummary,
      savePredictions = "final",
      sampling        = if (estrategia == "Submuestreo") "down" else NULL
    )
    usa_pesos <- estrategia == "Pesos por clase"
    set.seed(123)
    if (modelo == "Regresión logística") {
      train(resena_negativa ~ ., data = train_rl, method = "glmnet", family = "binomial",
            metric = "ROC", trControl = control, tuneGrid = mejor_logistica,
            weights = if (usa_pesos) pesos else NULL)
    } else {
      train(x = train_rf[, predictoras_rf], y = train_rf$resena_negativa, method = "ranger",
            metric = "ROC", trControl = control,
            tuneGrid = data.frame(mtry = mejor_rf$mtry, splitrule = "gini",
                                  min.node.size = mejor_rf$min.node.size),
            num.trees = n_arboles_rf, respect.unordered.factors = "order",
            weights = if (usa_pesos) pesos_rf else NULL)
    }
  }

  resultados <- list()
  for (i in seq_len(nrow(configuraciones))) {
    modelo     <- configuraciones$Modelo[i]
    estrategia <- configuraciones$Estrategia[i]
    ajuste <- correr_caret(modelo, estrategia)

    # Predicciones de validación (cada pedido predicho por el modelo que no lo vio)
    oof <- ajuste$pred[order(ajuste$pred$rowIndex), ]

    # ---------------------------------------------------------------------------
    # 3. TRAIN CONTRA VALIDACIÓN (sobreajuste)
    # ---------------------------------------------------------------------------
    # caret solo mide la parte de validación. Para comparar, se vuelve a entrenar
    # cada parte igual y se mide el AUC sobre los mismos datos con los que aprendió.
    auc_train <- sapply(names(folds_cv), function(f) {
      a <- ajustar_modelo(modelo, estrategia, folds_cv[[f]])
      auc_rango(a$predecir(a$x), a$y == "negativa")
    })
    auc_val <- ajuste$resample$ROC[match(names(folds_cv), ajuste$resample$Resample)]

    resultados[[i]] <- list(
      modelo = modelo, estrategia = estrategia,
      auc_train = auc_train, auc_val = auc_val,
      oof = data.frame(rowIndex = oof$rowIndex, prob = oof$negativa,
                       negativa = oof$obs == "negativa")
    )
  }

  cv <- list(resultados = resultados)
  saveRDS(cv, archivo_cv)
}


# -----------------------------------------------------------------------------
# 4. TABLA RESUMEN
# -----------------------------------------------------------------------------
tabla_cv <- do.call(rbind, lapply(cv$resultados, function(r) {
  m05 <- metricas_umbral(r$oof$prob, r$oof$negativa, 0.5)
  data.frame(
    Modelo       = r$modelo,
    Estrategia   = r$estrategia,
    AUC_train    = round(mean(r$auc_train), 3),
    AUC_val      = round(mean(r$auc_val), 3),
    AUC_val_de   = round(sd(r$auc_val), 3),
    Diferencia   = round(mean(r$auc_train) - mean(r$auc_val), 3),
    Recall_05    = round(m05[["Recall"]], 3),
    Precision_05 = round(m05[["Precision"]], 3),
    F1_05        = round(m05[["F1"]], 3),
    row.names = NULL
  )
}))
tabla_cv <- tabla_cv[order(tabla_cv$Modelo, tabla_cv$Estrategia), ]
tabla_cv

# Estrategia elegida por modelo: la de mayor AUC de validación. Si la diferencia
# es menor a 0,005 se considera un empate y se prefieren los pesos, porque usan
# todos los pedidos en vez de descartar la mayoría.
estrategia_elegida <- sapply(unique(tabla_cv$Modelo), function(m) {
  t <- tabla_cv[tabla_cv$Modelo == m, ]
  pesos_auc <- t$AUC_val[t$Estrategia == "Pesos por clase"]
  sub_auc   <- t$AUC_val[t$Estrategia == "Submuestreo"]
  if (sub_auc - pesos_auc >= 0.005) "Submuestreo" else "Pesos por clase"
})
estrategia_elegida

# Cuántos pedidos usa cada parte con submuestreo
n_train_parte <- round(mean(lengths(folds_cv)))
n_sub_parte   <- round(2 * mean(sapply(folds_cv, function(f) sum(y_neg[f]))))
c(con_pesos = n_train_parte, con_submuestreo = n_sub_parte)

# Gráfico train contra validación, por parte
datos_sobre <- do.call(rbind, lapply(cv$resultados, function(r) {
  data.frame(Modelo = r$modelo, Estrategia = r$estrategia,
             Parte = rep(seq_along(r$auc_train), 2),
             Conjunto = rep(c("Entrenamiento", "Validación"), each = length(r$auc_train)),
             AUC = c(r$auc_train, r$auc_val))
}))
datos_sobre$Parte <- factor(paste("Parte", datos_sobre$Parte))

g_sobreajuste <- ggplot(datos_sobre, aes(x = AUC, y = Parte)) +
  geom_line(aes(group = Parte), color = "grey60", linewidth = 1) +
  geom_point(aes(color = Conjunto), size = 2.8) +
  facet_grid(Estrategia ~ Modelo) +
  scale_color_manual(values = c("Entrenamiento" = "#B2182B", "Validación" = "#2166AC")) +
  scale_x_continuous(labels = function(x) format(x, decimal.mark = ",")) +
  labs(x = "AUC", y = NULL, color = NULL,
       title = "Entrenamiento contra validación en cada una de las 5 partes",
       subtitle = "Si los dos puntos están cerca, el modelo no está memorizando el entrenamiento") +
  theme_minimal(base_size = 12) +
  theme(legend.position = "top", plot.title.position = "plot",
        panel.grid.minor = element_blank(),
        strip.text = element_text(face = "bold"))
g_sobreajuste

ggsave("figuras/sobreajuste.png", g_sobreajuste, width = 10, height = 6, dpi = 150)


# -----------------------------------------------------------------------------
# 5. UMBRAL DE DECISIÓN (recall contra precisión)
# -----------------------------------------------------------------------------
# Se usa la predicción de validación de cada pedido del entrenamiento (la que hizo
# el modelo que no lo vio). Así el umbral se elige sin tocar la prueba.
#
# Regla: el umbral con mayor F2. Los dos errores no cuestan lo mismo para el
# negocio: una falsa alarma cuesta un correo, un cupón o priorizar un envío; una
# reseña negativa que no se detecta es un comentario público malo y quizá un
# cliente perdido. F2 le da el doble de peso al recall (detectar) que a la
# precisión. Como referencia se muestra también el umbral con mayor F1.
umbrales <- seq(0.05, 0.95, by = 0.01)

curvas_umbral <- do.call(rbind, lapply(unique(tabla_cv$Modelo), function(m) {
  r <- Filter(function(x) x$modelo == m && x$estrategia == estrategia_elegida[[m]],
              cv$resultados)[[1]]
  do.call(rbind, lapply(umbrales, function(u) {
    met <- metricas_umbral(r$oof$prob, r$oof$negativa, u)
    data.frame(Modelo = m, Umbral = u, Recall = met[["Recall"]],
               Precision = met[["Precision"]], F1 = met[["F1"]], F2 = met[["F2"]],
               Alertas = met[["Alertas"]])
  }))
}))

tabla_umbrales <- do.call(rbind, lapply(split(curvas_umbral, curvas_umbral$Modelo), function(d) {
  fila <- function(i, criterio) data.frame(
    Modelo = d$Modelo[i], Criterio = criterio, Umbral = d$Umbral[i],
    Recall = round(d$Recall[i], 3), Precision = round(d$Precision[i], 3),
    F1 = round(d$F1[i], 3), F2 = round(d$F2[i], 3),
    Alertas_por_100 = round(d$Alertas[i] / nrow(train_rl) * 100),
    row.names = NULL)
  rbind(fila(which.max(d$F2), "Mayor F2 (elegido)"),
        fila(which.max(d$F1), "Mayor F1 (referencia)"))
}))
rownames(tabla_umbrales) <- NULL
tabla_umbrales

umbrales_elegidos <- tabla_umbrales[tabla_umbrales$Criterio == "Mayor F2 (elegido)", ]
umbral_logistica <- umbrales_elegidos$Umbral[umbrales_elegidos$Modelo == "Regresión logística"]
umbral_rf        <- umbrales_elegidos$Umbral[umbrales_elegidos$Modelo == "Random Forest"]
c(logistica = umbral_logistica, random_forest = umbral_rf)

# Gráfico: recall, precisión y F2 según el umbral
datos_umbral <- rbind(
  data.frame(curvas_umbral[, c("Modelo", "Umbral")], Metrica = "Recall (detecta)",       Valor = curvas_umbral$Recall),
  data.frame(curvas_umbral[, c("Modelo", "Umbral")], Metrica = "Precisión (acierta)",    Valor = curvas_umbral$Precision),
  data.frame(curvas_umbral[, c("Modelo", "Umbral")], Metrica = "F2 (criterio elegido)", Valor = curvas_umbral$F2)
)
datos_umbral$Metrica <- factor(datos_umbral$Metrica,
                               levels = c("Recall (detecta)", "Precisión (acierta)", "F2 (criterio elegido)"))
marcas <- umbrales_elegidos
marcas$Etiqueta <- paste0("Umbral elegido: ", format(marcas$Umbral, decimal.mark = ","),
                          "\nRecall ", format(round(marcas$Recall * 100), decimal.mark = ","), " %",
                          " · Precisión ", format(round(marcas$Precision * 100), decimal.mark = ","), " %")

g_umbral <- ggplot(datos_umbral, aes(x = Umbral, y = Valor, color = Metrica)) +
  geom_vline(data = marcas, aes(xintercept = Umbral), linetype = "dashed", color = "grey40") +
  geom_line(linewidth = 1) +
  geom_label(data = marcas, aes(x = Umbral, y = 0.98, label = Etiqueta), inherit.aes = FALSE,
             hjust = -0.03, vjust = 1, size = 3.2, label.size = 0.2) +
  facet_wrap(~ Modelo) +
  scale_color_manual(values = c("Recall (detecta)" = "#B2182B", "Precisión (acierta)" = "#2166AC",
                                "F2 (criterio elegido)" = "#4D4D4D")) +
  scale_x_continuous(labels = function(x) format(x, decimal.mark = ",")) +
  scale_y_continuous(limits = c(0, 1), labels = function(x) paste0(format(x * 100), " %")) +
  labs(x = "Umbral: a partir de qué valor se marca un pedido como \"reseña negativa\"",
       y = NULL, color = NULL,
       title = "Elección del umbral: detectar más (recall) contra acertar más (precisión)",
       subtitle = "Calculado con la validación cruzada del entrenamiento. Se elige el umbral con mayor F2 (prioriza detectar).") +
  theme_minimal(base_size = 12) +
  theme(legend.position = "top", plot.title.position = "plot",
        panel.grid.minor = element_blank(), strip.text = element_text(face = "bold"))
g_umbral

ggsave("figuras/umbral.png", g_umbral, width = 11, height = 5.5, dpi = 150)
