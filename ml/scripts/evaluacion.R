# =============================================================================
# Evaluación y comparación de modelos (Dylan)
# Necesita: prob_logistica_prueba, test_rl, auc_cv_logistica (regresion_logistica.R)
#           prob_rf_prueba, auc_cv_rf                        (random_forest.R)
#           umbral_logistica, umbral_rf                      (desbalance_validacion.R)
# Crea: matrices             (matriz de confusión de cada modelo, de caret)
#       tabla_matrices       (los cuatro casos de cada matriz, con conteo y %)
#       roc_logistica, roc_rf, ic_auc_logistica, ic_auc_rf
#       prueba_delong        (comparación de las dos curvas ROC)
#       tabla_comparativa    (todas las métricas de los dos modelos y la referencia)
#       modelo_elegido
#       g_matrices, g_roc
# Guarda: figuras/matrices_confusion.png, figuras/curvas_roc.png
#
# Todo se mide sobre el conjunto de PRUEBA, que ningún modelo vio al entrenar ni
# al elegir hiperparámetros, estrategia o umbral. No se elige nada con la prueba:
# los umbrales ya vienen de la validación cruzada.
# =============================================================================

library(caret)
library(pROC)
library(ggplot2)

dir.create("figuras", showWarnings = FALSE)

if (!exists("prob_logistica_prueba")) source("scripts/regresion_logistica.R")
if (!exists("prob_rf_prueba"))        source("scripts/random_forest.R")
if (!exists("umbral_logistica"))      source("scripts/desbalance_validacion.R")


# -----------------------------------------------------------------------------
# 1. CLASE REAL Y PREDICCIONES CON LOS UMBRALES ELEGIDOS
# -----------------------------------------------------------------------------
# La clase real es la misma para los dos modelos (mismos pedidos, mismo orden).
real <- test_rl$resena_negativa
stopifnot(length(real) == length(prob_logistica_prueba),
          length(real) == length(prob_rf_prueba))

modelos <- list(
  "Regresión logística" = list(prob = prob_logistica_prueba, umbral = umbral_logistica,
                               auc_cv = auc_cv_logistica),
  "Random Forest"       = list(prob = prob_rf_prueba, umbral = umbral_rf,
                               auc_cv = auc_cv_rf)
)

clasificar <- function(prob, umbral) {
  factor(ifelse(prob >= umbral, "negativa", "no_negativa"), levels = levels(real))
}


# -----------------------------------------------------------------------------
# 2. MATRICES DE CONFUSIÓN
# -----------------------------------------------------------------------------
# "negativa" es la clase positiva: la que queremos detectar.
matrices <- lapply(modelos, function(m) {
  confusionMatrix(clasificar(m$prob, m$umbral), real, positive = "negativa", mode = "everything")
})

# Los cuatro casos de cada matriz, con nombres del negocio
casos <- function(cm) {
  t <- cm$table
  data.frame(
    Caso = c("Detectada (verdadero positivo)", "Falsa alarma (falso positivo)",
             "Se escapó (falso negativo)", "Bien descartada (verdadero negativo)"),
    Prediccion = c("negativa", "negativa", "no_negativa", "no_negativa"),
    Real       = c("negativa", "no_negativa", "negativa", "no_negativa"),
    Pedidos = c(t["negativa", "negativa"], t["negativa", "no_negativa"],
                t["no_negativa", "negativa"], t["no_negativa", "no_negativa"])
  )
}
tabla_matrices <- do.call(rbind, lapply(names(matrices), function(n) {
  d <- casos(matrices[[n]])
  data.frame(Modelo = n, d, Pct_prueba = round(d$Pedidos / length(real) * 100, 1))
}))
tabla_matrices

# Gráfico: las dos matrices lado a lado. Verde = acierto, rojo = error.
datos_mat <- tabla_matrices
datos_mat$Prediccion <- factor(ifelse(datos_mat$Prediccion == "negativa", "Negativa", "No negativa"),
                               levels = c("Negativa", "No negativa"))
datos_mat$Real <- factor(ifelse(datos_mat$Real == "negativa", "Negativa", "No negativa"),
                         levels = c("No negativa", "Negativa"))
datos_mat$Resultado <- ifelse(datos_mat$Prediccion == as.character(datos_mat$Real), "Acierto", "Error")
datos_mat$Etiqueta <- paste0(format(datos_mat$Pedidos, big.mark = " "), "\n",
                             sub("\\s*\\(.*", "", datos_mat$Caso), "\n",
                             format(datos_mat$Pct_prueba, decimal.mark = ","), " %")
datos_mat$Modelo <- factor(paste0(datos_mat$Modelo, " (umbral ",
                                  format(sapply(modelos, `[[`, "umbral")[datos_mat$Modelo],
                                         nsmall = 2, decimal.mark = ","), ")"),
                           levels = paste0(names(modelos), " (umbral ",
                                           format(sapply(modelos, `[[`, "umbral"), nsmall = 2, decimal.mark = ","), ")"))

g_matrices <- ggplot(datos_mat, aes(x = Prediccion, y = Real, fill = Resultado)) +
  geom_tile(color = "white", linewidth = 1.5, alpha = 0.85) +
  geom_text(aes(label = Etiqueta), size = 3.6, lineheight = 0.95) +
  facet_wrap(~ Modelo) +
  scale_fill_manual(values = c("Acierto" = "#A6D96A", "Error" = "#F4A582")) +
  labs(x = "Predicción del modelo", y = "Reseña real", fill = NULL,
       title = "Matrices de confusión sobre el conjunto de prueba",
       subtitle = paste0(format(length(real), big.mark = " "),
                         " pedidos que ningún modelo vio. El % es sobre el total de la prueba.")) +
  theme_minimal(base_size = 12) +
  theme(legend.position = "top", plot.title.position = "plot",
        panel.grid = element_blank(), strip.text = element_text(face = "bold"))
g_matrices

ggsave("figuras/matrices_confusion.png", g_matrices, width = 11, height = 5.5, dpi = 150)


# -----------------------------------------------------------------------------
# 3. CURVAS ROC Y AUC
# -----------------------------------------------------------------------------
# La curva ROC muestra, para todos los umbrales posibles, cuántas negativas se
# detectan (recall) contra cuántas falsas alarmas se dan (1 - especificidad).
# El AUC resume la curva en un número: la probabilidad de que el modelo le dé más
# riesgo a un pedido negativo que a uno no negativo, tomados al azar.
# El intervalo de confianza del 95 % es el de DeLong.
# No se usa el umbral "best" de pROC: elegirlo con la prueba sería hacer trampa.
# Los umbrales ya se eligieron con la validación cruzada.
curva <- function(prob) {
  roc(real, prob, levels = c("no_negativa", "negativa"), direction = "<", quiet = TRUE)
}
roc_logistica <- curva(prob_logistica_prueba)
roc_rf        <- curva(prob_rf_prueba)

ic_auc_logistica <- ci.auc(roc_logistica)
ic_auc_rf        <- ci.auc(roc_rf)

# ¿La diferencia entre las dos curvas es real o puede ser casualidad?
# La prueba de DeLong compara dos AUC medidos sobre los mismos pedidos.
prueba_delong <- roc.test(roc_logistica, roc_rf, method = "delong")
prueba_delong

# Gráfico: las dos curvas y el punto del umbral elegido en cada una
nombre_curva <- function(n, r, ic) {
  paste0(n, ": AUC ", format(round(as.numeric(auc(r)), 3), nsmall = 3, decimal.mark = ","),
         " (IC 95 %: ", format(round(ic[1], 3), nsmall = 3, decimal.mark = ","), " a ",
         format(round(ic[3], 3), nsmall = 3, decimal.mark = ","), ")")
}
etiquetas_roc <- c(
  "Regresión logística" = nombre_curva("Regresión logística", roc_logistica, ic_auc_logistica),
  "Random Forest"       = nombre_curva("Random Forest", roc_rf, ic_auc_rf)
)
datos_roc <- rbind(
  data.frame(Modelo = "Regresión logística", FPR = 1 - roc_logistica$specificities,
             Recall = roc_logistica$sensitivities),
  data.frame(Modelo = "Random Forest", FPR = 1 - roc_rf$specificities,
             Recall = roc_rf$sensitivities)
)
datos_roc <- datos_roc[order(datos_roc$Modelo, datos_roc$FPR, datos_roc$Recall), ]
datos_roc$Modelo <- factor(etiquetas_roc[datos_roc$Modelo], levels = etiquetas_roc)

puntos_umbral <- do.call(rbind, lapply(names(matrices), function(n) {
  cm <- matrices[[n]]
  data.frame(Modelo = factor(etiquetas_roc[[n]], levels = etiquetas_roc),
             FPR = 1 - cm$byClass[["Specificity"]], Recall = cm$byClass[["Recall"]],
             Etiqueta = paste0("Umbral ", format(modelos[[n]]$umbral, nsmall = 2, decimal.mark = ",")))
}))

colores_modelo <- setNames(c("#E08214", "#2166AC"), etiquetas_roc)

g_roc <- ggplot(datos_roc, aes(x = FPR, y = Recall, color = Modelo)) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed", color = "grey60") +
  geom_line(linewidth = 1) +
  geom_point(data = puntos_umbral, size = 3.5) +
  geom_label(data = puntos_umbral, aes(label = Etiqueta), size = 3.2,
             nudge_x = c(0.09, -0.09), nudge_y = c(-0.04, 0.05), show.legend = FALSE) +
  annotate("text", x = 0.75, y = 0.68, label = "Modelo al azar (AUC 0,5)",
           color = "grey50", size = 3.4, angle = 36) +
  scale_color_manual(values = colores_modelo) +
  scale_x_continuous(labels = function(x) paste0(x * 100, " %")) +
  scale_y_continuous(labels = function(x) paste0(x * 100, " %")) +
  coord_equal() +
  labs(x = "Falsas alarmas: % de las no negativas que se marcan (1 - especificidad)",
       y = "Recall: % de las negativas que se detectan",
       color = NULL,
       title = "Curvas ROC sobre el conjunto de prueba",
       subtitle = "Cuanto más arriba a la izquierda, mejor. El punto marca el umbral elegido con la validación cruzada.") +
  guides(color = guide_legend(ncol = 1)) +
  theme_minimal(base_size = 12) +
  theme(legend.position = "top", plot.title.position = "plot",
        panel.grid.minor = element_blank())
g_roc

ggsave("figuras/curvas_roc.png", g_roc, width = 9, height = 8.5, dpi = 150)


# -----------------------------------------------------------------------------
# 4. TABLA COMPARATIVA
# -----------------------------------------------------------------------------
# F2 es el criterio con el que Karol eligió los umbrales: le da el doble de peso
# al recall que a la precisión.
f_beta <- function(precision, recall, b) {
  ifelse(is.na(precision) | precision + recall == 0, NA,
         (1 + b^2) * precision * recall / (b^2 * precision + recall))
}

fila_modelo <- function(n) {
  cm <- matrices[[n]]
  r  <- if (n == "Random Forest") roc_rf else roc_logistica
  rec  <- cm$byClass[["Recall"]]
  prec <- cm$byClass[["Precision"]]
  data.frame(
    Modelo          = n,
    Umbral          = modelos[[n]]$umbral,
    AUC_cv          = round(modelos[[n]]$auc_cv, 3),
    AUC_prueba      = round(as.numeric(auc(r)), 3),
    Accuracy        = round(cm$overall[["Accuracy"]], 3),
    Recall          = round(rec, 3),
    Precision       = round(prec, 3),
    Especificidad   = round(cm$byClass[["Specificity"]], 3),
    F1              = round(cm$byClass[["F1"]], 3),
    F2              = round(f_beta(prec, rec, 2), 3),
    Alertas_por_100 = round(mean(clasificar(modelos[[n]]$prob, modelos[[n]]$umbral) == "negativa") * 100),
    row.names = NULL
  )
}

# Referencia: un "modelo" que dice siempre "no negativa". Acierta mucho porque
# la mayoría de los pedidos son buenos, pero no detecta ni una reseña negativa.
# Sirve para mostrar por qué el accuracy solo no alcanza para elegir.
referencia <- data.frame(
  Modelo = "Referencia: siempre \"no negativa\"", Umbral = NA, AUC_cv = NA, AUC_prueba = 0.5,
  Accuracy = round(mean(real == "no_negativa"), 3), Recall = 0, Precision = NA,
  Especificidad = 1, F1 = NA, F2 = NA, Alertas_por_100 = 0
)

tabla_comparativa <- rbind(fila_modelo("Regresión logística"), fila_modelo("Random Forest"), referencia)
tabla_comparativa


# -----------------------------------------------------------------------------
# 5. ELECCIÓN DEL MEJOR MODELO
# -----------------------------------------------------------------------------
# Regla, la misma que se usó en todo el proyecto:
# 1. Mayor AUC en la prueba (no depende del umbral).
# 2. Si el AUC empata (diferencia no significativa en DeLong), decide el F2, el
#    criterio de negocio con el que se eligieron los umbrales.
modelos_reales <- tabla_comparativa[tabla_comparativa$Modelo %in% names(modelos), ]
diferencia_significativa <- prueba_delong$p.value < 0.05

modelo_elegido <- if (diferencia_significativa) {
  modelos_reales$Modelo[which.max(modelos_reales$AUC_prueba)]
} else {
  modelos_reales$Modelo[which.max(modelos_reales$F2)]
}
modelo_elegido

# Cifras para el texto
fila_rl <- modelos_reales[modelos_reales$Modelo == "Regresión logística", ]
fila_rf <- modelos_reales[modelos_reales$Modelo == "Random Forest", ]
mat_rl  <- tabla_matrices[tabla_matrices$Modelo == "Regresión logística", ]
mat_rf  <- tabla_matrices[tabla_matrices$Modelo == "Random Forest", ]

