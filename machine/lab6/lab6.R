data <- read.csv("ford.csv", stringsAsFactors = TRUE)

# Удаление строк с пропущенными значениями
data <- na.omit(data)

# Пробелы
is_fac <- vapply(data, is.factor, logical(1))
data[is_fac] <- lapply(data[is_fac], function(f) factor(trimws(as.character(f))))

#удаляем анамольные значения, чтобы коэфф. детерминации у лог. моделей не уходил в отрицательные значения
bad <- with(data, year > 2026 | engineSize <= 0 | mpg <= 0 | price <= 0)
cat("Аномальных строк:", sum(bad), "\n")
data <- droplevels(data[!bad, ])

str(data)

normalize <- function(x) {
  (x - mean(x)) / sd(x)
}

# Числовые предикторы
numeric_cols <- c("year", "mileage", "tax", "mpg", "engineSize")
# Категориальные предикторы
categorical_cols <- c("model", "transmission", "fuelType")

# Label Encoding, нормировка
data_model <- data
data_model[numeric_cols] <- lapply(data_model[numeric_cols], normalize)
data_model[categorical_cols] <- lapply(data_model[categorical_cols], as.numeric)

model <- lm(price ~ ., data = data_model)

# One Hot Encoding
library(caret)
dummy <- dummyVars(~ model + transmission + fuelType, data = data, fullRank = TRUE)
data_ohe <- data.frame(predict(dummy, newdata = data))
data_ohe <- cbind(data[, c("year", "mileage", "tax", "mpg", "engineSize", "price")], data_ohe)
data_ohe[numeric_cols] <- lapply(data_ohe[numeric_cols], normalize)

model_O_H_encoded <- lm(price ~ ., data = data_ohe)

# log(price)
data_ohe_log <- data_ohe
data_ohe_log$price <- log(data_ohe_log$price)
model_log_response <- lm(price ~ ., data = data_ohe_log)

# sqrt(price)
data_ohe_sqrt <- data_ohe
data_ohe_sqrt$price <- sqrt(data_ohe_sqrt$price)
model_sqrt_response <- lm(price ~ ., data = data_ohe_sqrt)

# преобразованный признак log_mileage
data_ohe_trans <- data_ohe
data_ohe_trans$log_mileage <- normalize(log(data$mileage + 1))
model_transformed_feature <- lm(price ~ ., data = data_ohe_trans)

# log(price) + log_mileage
data_ohe_trans_log <- data_ohe_trans
data_ohe_trans_log$price <- log(data_ohe_trans_log$price)
model_log_response_transformed_feature <- lm(price ~ ., data = data_ohe_trans_log)

summary(model)
summary(model_O_H_encoded)
summary(model_log_response)
summary(model_sqrt_response)
summary(model_transformed_feature)
summary(model_log_response_transformed_feature)

# Метрики всех моделей на исходной шкале price
metrics_price <- function(y_true, y_pred, name) {
  r2  <- 1 - sum((y_true - y_pred)^2) / sum((y_true - mean(y_true))^2)
  rmse <- sqrt(mean((y_true - y_pred)^2))
  mae  <- mean(abs(y_true - y_pred))
  cat(sprintf("%-48s R2=%.4f  RMSE=%.1f  MAE=%.1f\n", name, r2, rmse, mae))
}

y_true <- data$price

metrics_price(y_true,
              predict(model, newdata = data_model),
              "model (price)")

metrics_price(y_true,
              predict(model_O_H_encoded, newdata = data_ohe),
              "model_O_H_encoded (price)")

# log-модель: exp + поправка Дюана
pred_log <- predict(model_log_response, newdata = data_ohe_log)
smear_log <- mean(exp(residuals(model_log_response)))
metrics_price(y_true,
              exp(pred_log) * smear_log,
              "model_log_response (exp + smearing)")

# sqrt-модель: обратное возведение в квадрат
pred_sqrt <- predict(model_sqrt_response, newdata = data_ohe_sqrt)
metrics_price(y_true,
              pred_sqrt^2,
              "model_sqrt_response (^2)")

metrics_price(y_true,
              predict(model_transformed_feature, newdata = data_ohe_trans),
              "model_transformed_feature (price)")

# log + log_mileage: exp + поправка
pred_log_t  <- predict(model_log_response_transformed_feature, newdata = data_ohe_trans_log)
smear_log_t <- mean(exp(residuals(model_log_response_transformed_feature)))
metrics_price(y_true,
              exp(pred_log_t) * smear_log_t,
              "model_log_response_transformed_feature (exp + smearing)")

# Визуальная проверка
par(mfrow = c(2, 2))
plot(model)
par(mfrow = c(1, 1))

# Новый объект
new_car <- data.frame(
  model = factor("Focus", levels = levels(data$model)),
  transmission = factor("Manual", levels = levels(data$transmission)),
  fuelType  = factor("Petrol", levels = levels(data$fuelType)),
  year  = 2019,
  mileage  = 15000,
  tax  = 145,
  mpg  = 60.1,
  engineSize = 1.0
)

# Нормировка
new_car$year <- (new_car$year - mean(data$year)) / sd(data$year)
new_car$mileage <- (new_car$mileage - mean(data$mileage)) / sd(data$mileage)
new_car$tax <- (new_car$tax - mean(data$tax)) / sd(data$tax)
new_car$mpg  <- (new_car$mpg - mean(data$mpg)) / sd(data$mpg)
new_car$engineSize <- (new_car$engineSize - mean(data$engineSize)) / sd(data$engineSize)

# log_mileage считаем от исходного пробега
new_car$log_mileage <- (log(15000 + 1) - mean(log(data$mileage + 1))) /
  sd(log(data$mileage + 1))

# One Hot Encoding 
new_car_ohe <- data.frame(predict(dummy, newdata = new_car))


new_car_final <- new_car[, numeric_cols]
new_car_final$log_mileage <- new_car$log_mileage
new_car_final <- cbind(new_car_final, new_car_ohe)

# Приводим порядок и состав колонок к обучающим
train_cols <- setdiff(names(data_ohe_trans_log), "price")

new_car_final <- new_car_final[, train_cols, drop = FALSE]

# Прогноз
pred_log   <- predict(model_log_response_transformed_feature, newdata = new_car_final)
pred_price <- exp(pred_log) * smear_log_t
cat("Прогнозируемая цена:", round(pred_price, 2))
