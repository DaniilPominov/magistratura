# Лабораторная работа 8. Отбор признаков и уменьшение размерности
# Вариант 11: Задание 2 - исключение переменных с большими значениями статистики VIF
# Поминов Даниил

suppressMessages({
  library(readxl)
  library(car)
  library(glmnet)
})

data_path <- "Flat98.xlsx"
fig_dir   <- "lab8_figures_Pominov"
dir.create(fig_dir, showWarnings = FALSE)

# ---------------------------------------------------------------- 0. Данные
raw <- as.data.frame(read_excel(data_path, sheet = "Data"))
vars <- c("price", "rooms", "totsp", "livsp", "kitsp", "dist",
          "metrdist", "walk", "brick", "tel", "bal", "floor")
dat <- raw[, vars]
cat("Всего строк в файле:", nrow(dat), "\n")
cat("Пропусков по столбцам:\n")
print(colSums(is.na(dat)))
dat <- na.omit(dat)
cat("Полных наблюдений после na.omit:", nrow(dat), "\n\n")

preds <- setdiff(vars, "price")

# ------------------------------------------------------- 1. Разбиение 7:3
set.seed(2024)
n <- nrow(dat)
train_idx <- sample(seq_len(n), size = floor(0.7 * n))
train <- dat[train_idx, ]
test  <- dat[-train_idx, ]
cat("Обучающая выборка:", nrow(train), "| тестовая:", nrow(test), "\n\n")

# ------------------------------------------------------------ метрики
metrics <- function(actual, predicted) {
  e  <- actual - predicted
  r2 <- 1 - sum(e^2) / sum((actual - mean(actual))^2)
  c(R2   = r2,
    MSE  = mean(e^2),
    RMSE = sqrt(mean(e^2)),
    MAE  = mean(abs(e)),
    MAPE = 100 * mean(abs(e) / actual))
}

eval_model <- function(model, name, predict_fun, train_data = train, test_data = test) {
  tr <- predict_fun(model, train_data)
  te <- predict_fun(model, test_data)
  rbind(
    data.frame(Модель = name, Выборка = "Обучающая", n = nrow(train),
               t(metrics(train$price, tr))),
    data.frame(Модель = name, Выборка = "Тестовая", n = nrow(test),
               t(metrics(test$price, te)))
  )
}

# ------------------------------------------ модель 1: все предикторы
f_full <- as.formula(paste("price ~", paste(preds, collapse = " + ")))
m1 <- lm(f_full, data = train)
cat("=== Модель 1: МНК на всех предикторах ===\n")
print(summary(m1))
cat("\nVIF модели 1:\n")
vif1 <- vif(m1)
print(round(sort(vif1, decreasing = TRUE), 2))
cat("\n")

# ------------------- модель 2: пошаговое исключение по VIF (вариант 11)
cat("=== Модель 2: исключение переменных с большим VIF ===\n")
vif_limit <- 10   # классический порог (ISL, п. 3.6.3): VIF > 10 - серьёзная мультиколлинеарность
vif_path <- list()
cur <- preds
step <- 0
repeat {
  step <- step + 1
  f_cur <- as.formula(paste("price ~", paste(cur, collapse = " + ")))
  v <- vif(lm(f_cur, data = train))
  vif_path[[step]] <- data.frame(
    Шаг = step - 1,
    Переменных = length(cur),
    Максимальный_VIF = max(v),
    Переменная = names(which.max(v))
  )
  cat(sprintf("Шаг %d: предикторов %2d, max VIF = %6.2f (%s)\n",
              step - 1, length(cur), max(v), names(which.max(v))))
  print(round(sort(v, decreasing = TRUE), 2))
  cat("\n")
  if (max(v) <= vif_limit) break
  cur <- setdiff(cur, names(which.max(v)))
}
vif_table <- do.call(rbind, vif_path)
print(vif_table, row.names = FALSE)

f_sel <- as.formula(paste("price ~", paste(cur, collapse = " + ")))
m2 <- lm(f_sel, data = train)
cat("\nОставленные предикторы:", paste(cur, collapse = ", "), "\n")
print(summary(m2))
cat("\nVIF модели 2:\n")
print(round(vif(m2), 2))
cat("\n")

# Дополнительно: более строгий порог VIF > 5 (что произойдёт, если продолжить отбор)
cur5 <- cur
repeat {
  f5 <- as.formula(paste("price ~", paste(cur5, collapse = " + ")))
  v5 <- vif(lm(f5, data = train))
  if (max(v5) <= 5) break
  cur5 <- setdiff(cur5, names(which.max(v5)))
}
m2_strict <- lm(as.formula(paste("price ~", paste(cur5, collapse = " + "))),
                data = train)
cat("Для сравнения: при строгом пороге VIF > 5 дополнительно исключён(ы)",
    paste(setdiff(cur, cur5), collapse = ", "), "\n")
cat("Оставшиеся предикторы:", paste(cur5, collapse = ", "), "\n\n")

# ---------------------------------------------------- модели 3-4: glmnet
x_train <- model.matrix(f_full, data = train)[, -1]
y_train <- train$price
x_test  <- model.matrix(f_full, data = test)[, -1]
y_test  <- test$price

set.seed(2024)
cv_ridge <- cv.glmnet(x_train, y_train, alpha = 0, nfolds = 10)
set.seed(2024)
cv_lasso <- cv.glmnet(x_train, y_train, alpha = 1, nfolds = 10)

cat("=== Модель 3: ридж-регрессия (glmnet, alpha = 0) ===\n")
cat("lambda.min =", round(cv_ridge$lambda.min, 4),
    "| lambda.1se =", round(cv_ridge$lambda.1se, 4), "\n")
ridge_coef <- as.vector(coef(cv_ridge, s = "lambda.min"))[-1]
names(ridge_coef) <- colnames(x_train)
print(round(ridge_coef, 4))

cat("\n=== Модель 4: лассо-регрессия (glmnet, alpha = 1) ===\n")
cat("lambda.min =", round(cv_lasso$lambda.min, 4),
    "| lambda.1se =", round(cv_lasso$lambda.1se, 4), "\n")
lasso_coef <- as.vector(coef(cv_lasso, s = "lambda.min"))[-1]
names(lasso_coef) <- colnames(x_train)
print(round(lasso_coef, 4))
cat("Ненулевых коэффициентов в лассо:", sum(lasso_coef != 0), "из",
    length(lasso_coef), "\n")
cat("Отобраны лассо:", paste(names(lasso_coef)[lasso_coef != 0], collapse = ", "),
    "\n\n")

# Сравнение двух правил выбора lambda (для обсуждения интерпретируемости)
lam_tab <- data.frame()
for (spec in list(
  list(nm = "Ридж, lambda.min", fit = cv_ridge, s = "lambda.min"),
  list(nm = "Ридж, lambda.1se", fit = cv_ridge, s = "lambda.1se"),
  list(nm = "Лассо, lambda.min", fit = cv_lasso, s = "lambda.min"),
  list(nm = "Лассо, lambda.1se", fit = cv_lasso, s = "lambda.1se")
)) {
  b   <- as.vector(coef(spec$fit, s = spec$s))[-1]
  p   <- as.vector(predict(spec$fit, newx = x_test, s = spec$s))
  lam_tab <- rbind(lam_tab, data.frame(
    Вариант = spec$nm,
    lambda = round(spec$fit[[spec$s]], 4),
    Ненулевых = sum(b != 0),
    R2_test = round(1 - sum((y_test - p)^2) / sum((y_test - mean(y_test))^2), 4),
    MSE_test = round(mean((y_test - p)^2), 3)
  ))
}
cat("Сравнение правил выбора lambda:\n")
print(lam_tab, row.names = FALSE)
cat("\n")

pred_ridge <- function(model, newdata) {
  as.vector(predict(model, newx = model.matrix(f_full, data = newdata)[, -1],
                    s = "lambda.min"))
}
pred_lasso <- function(model, newdata) {
  as.vector(predict(model, newx = model.matrix(f_full, data = newdata)[, -1],
                    s = "lambda.min"))
}

# -------------------------------------------------------- модель 5: PCR
cat("=== Модель 5: регрессия на главные компоненты ===\n")
pc_fit <- prcomp(train[, preds], center = TRUE, scale. = TRUE)
cat("Собственные значения и объяснённая дисперсия:\n")
print(summary(pc_fit))
cum_var <- summary(pc_fit)$importance["Cumulative Proportion", ]
k <- which(cum_var >= 0.90)[1]
cat("\nВыбрано главных компонент (накопленная дисперсия >= 90%):", k, "\n")
cat("Накопленная дисперсия при k =", k, ":", round(cum_var[k], 4), "\n\n")

pcr_data <- function(d) {
  as.data.frame(predict(pc_fit, newdata = d[, preds]))[, seq_len(k), drop = FALSE]
}
train_pcr <- cbind(price = train$price, pcr_data(train))
test_pcr  <- cbind(price = test$price,  pcr_data(test))
f_pcr <- as.formula(paste("price ~", paste0("PC", seq_len(k), collapse = " + ")))
m5 <- lm(f_pcr, data = train_pcr)
print(summary(m5))

# Как меняется качество при разном числе компонент
pcr_tab <- data.frame()
for (kk in seq_len(length(preds))) {
  dd <- data.frame(price = train$price,
                   predict(pc_fit, newdata = train[, preds])[, seq_len(kk), drop = FALSE])
  mm <- lm(price ~ ., data = dd)
  pt <- predict(mm, newdata = data.frame(
    price = test$price,
    predict(pc_fit, newdata = test[, preds])[, seq_len(kk), drop = FALSE]))
  pcr_tab <- rbind(pcr_tab, data.frame(
    k = kk,
    Накопленная_дисперсия = round(cum_var[kk], 3),
    R2_тест = round(1 - sum((test$price - pt)^2) /
                      sum((test$price - mean(test$price))^2), 3),
    MSE_тест = round(mean((test$price - pt)^2), 1)
  ))
}
cat("\nКачество PCR при разном числе компонент:\n")
print(pcr_tab, row.names = FALSE)
cat("\n")

# --------------------------------------------------------- сводные метрики
pred_lm <- function(model, newdata) as.vector(predict(model, newdata = newdata))

res <- rbind(
  eval_model(m1, "1. МНК, все предикторы", pred_lm),
  eval_model(m2, "2. МНК, отбор по VIF", pred_lm),
  eval_model(cv_ridge, "3. Ридж", pred_ridge),
  eval_model(cv_lasso, "4. Лассо", pred_lasso),
  eval_model(m5, "5. PCR", pred_lm, train_data = train_pcr, test_data = test_pcr)
)
res[, 4:8] <- round(res[, 4:8], 3)
cat("\n=== Сводная таблица метрик ===\n")
print(res, row.names = FALSE)

cat("\nСтрогий порог VIF > 5 (для обсуждения):\n")
res_strict <- eval_model(m2_strict, "2*. МНК, VIF > 5", pred_lm)
res_strict[, 4:8] <- round(res_strict[, 4:8], 3)
print(res_strict, row.names = FALSE)

# ------------------------------------------------------------- графики
# Рис. 1: VIF до и после отбора
png(file.path(fig_dir, "lab8_vif.png"), width = 1900, height = 900, res = 170)
par(mfrow = c(1, 2), mar = c(4.6, 7.2, 3.2, 1.2), cex.main = 1.0)
v1 <- sort(vif1)
cols1 <- ifelse(v1 > 10, "#c0392b", ifelse(v1 > 5, "#e67e22", "#2e86c1"))
barplot(v1, horiz = TRUE, las = 1, col = cols1, border = NA,
        xlab = "VIF", main = "Модель 1: все предикторы", cex.names = 0.9)
abline(v = 10, lty = 2, col = "grey20")
abline(v = 5, lty = 3, col = "grey55")
mtext("порог 10", side = 3, line = 0.2, at = 10, cex = 0.75, col = "grey20")
mtext("5", side = 3, line = 0.2, at = 5, cex = 0.7, col = "grey55")
v2 <- sort(vif(m2))
barplot(v2, horiz = TRUE, las = 1, border = NA, col = "#27ae60",
        xlim = c(0, max(v1)), xlab = "VIF", main = "Модель 2: после отбора", cex.names = 0.9)
abline(v = 10, lty = 2, col = "grey20")
abline(v = 5, lty = 3, col = "grey55")
invisible(dev.off())

# Рис. 2: кривые кросс-валидации
png(file.path(fig_dir, "lab8_cv.png"), width = 1900, height = 850, res = 170)
par(mfrow = c(1, 2), mar = c(4.6, 4.8, 5.4, 1.2))
plot(cv_ridge, main = "", xlab = expression(log(lambda)))
title(main = "Ридж: MSE кросс-валидации", line = 3.0)
plot(cv_lasso, main = "", xlab = expression(log(lambda)))
title(main = "Лассо: MSE кросс-валидации", line = 3.0)
invisible(dev.off())

# Рис. 3: объяснённая дисперсия PCR
png(file.path(fig_dir, "lab8_pcr.png"), width = 1700, height = 950, res = 170)
par(mar = c(4.6, 4.8, 3.0, 4.6))
var_exp <- summary(pc_fit)$importance["Proportion of Variance", ]
bp <- barplot(var_exp, col = "#5dade2", border = NA, ylim = c(0, 0.65),
              xlab = "Главная компонента", ylab = "Доля объяснённой дисперсии",
              main = "Метод главных компонент (обучающая выборка)")
par(new = TRUE)
plot(bp, cum_var, type = "b", pch = 19, col = "#c0392b", lwd = 2,
     axes = FALSE, xlab = "", ylab = "", ylim = c(0, 1.05))
axis(4, at = seq(0, 1, 0.2), col = "#c0392b", col.axis = "#c0392b")
mtext("Накопленная доля", side = 4, line = 3, col = "#c0392b", cex = 0.85)
abline(h = 0.90, lty = 2, col = "grey35")
abline(v = bp[k], lty = 3, col = "#c0392b")
legend("topleft", bty = "n", cex = 0.85,
       legend = c("Доля дисперсии PC", "Накопленная доля"),
       fill = c("#5dade2", NA), border = c(NA, NA),
       lty = c(NA, 1), pch = c(NA, 19), col = c(NA, "#c0392b"))
invisible(dev.off())

# Рис. 4: факт против прогноза на тестовой выборке
preds_list <- list(
  "1. МНК (все)"      = pred_lm(m1, test),
  "2. МНК (VIF)"      = pred_lm(m2, test),
  "3. Ридж"           = pred_ridge(cv_ridge, test),
  "4. Лассо"          = pred_lasso(cv_lasso, test),
  "5. PCR"            = pred_lm(m5, test_pcr)
)
png(file.path(fig_dir, "lab8_predicted.png"), width = 1900, height = 1550, res = 165)
par(mfrow = c(2, 3), mar = c(4.4, 4.4, 2.8, 1.0), cex.main = 0.95)
for (nm in names(preds_list)) {
  p <- preds_list[[nm]]
  lim <- c(0, quantile(test$price, 0.99))
  plot(test$price, p, pch = 16, cex = 0.5, col = adjustcolor("steelblue", 0.45),
       xlim = lim, ylim = lim, main = nm,
       xlab = "Фактическая цена", ylab = "Прогноз")
  abline(0, 1, col = "red", lwd = 2)
  r2t <- round(1 - sum((test$price - p)^2) / sum((test$price - mean(test$price))^2), 3)
  legend("topleft", bty = "n", cex = 0.9, legend = bquote(R^2 == .(r2t)))
}
# шестая панель: сравнение R2 на тестовой выборке
res_test <- res[res$Выборка == "Тестовая", ]
barplot(res_test$R2, names.arg = c("1. МНК\n(все)", "2. VIF", "3. Ридж",
                                   "4. Лассо", "5. PCR"),
        col = c("#7f8c8d", "#27ae60", "#2980b9", "#8e44ad", "#e67e22"),
        border = NA, ylim = c(0, 0.7), las = 1, cex.names = 0.8,
        main = "R² на тестовой выборке", ylab = "R²")
abline(h = seq(0, 0.6, 0.2), col = "white", lty = 1)
invisible(dev.off())

# ------------------------------------------------ сохранение результатов
write.csv(res, "lab8_metrics.csv", row.names = FALSE)
cat("\nРисунки сохранены в папке '", fig_dir, "':\n", sep = "")
print(list.files(fig_dir))
