library(readxl)
library(quantreg)

data_path <- "Flat98.xlsx"
fig_dir   <- "lab7_figures_Pominov"
dir.create(fig_dir, showWarnings = FALSE)

raw <- read_excel(data_path)
dat <- as.data.frame(raw[, c("price", "rooms")])
dat <- na.omit(dat)

grp <- data.frame(
  rooms  = sort(unique(dat$rooms)),
  n      = as.vector(table(dat$rooms)),
  mean   = tapply(dat$price, dat$rooms, mean),
  median = tapply(dat$price, dat$rooms, median),
  sd     = tapply(dat$price, dat$rooms, sd)
)
print(round(grp, 2), row.names = FALSE)

cat("Пирсон:  r =", round(cor(dat$price, dat$rooms), 4), "\n")
print(cor.test(dat$price, dat$rooms))
cat("Спирмен:\n")
print(suppressWarnings(cor.test(dat$price, dat$rooms, method = "spearman")))

set.seed(1)
n <- nrow(dat)
train_idx <- sample(seq_len(n), size = floor(0.7 * n))
train <- dat[train_idx, ]
test  <- dat[-train_idx, ]
cat("Обучающая:", nrow(train), "| тестовая:", nrow(test), "\n")

m_lm <- lm(price ~ rooms, data = train)
print(summary(m_lm))
print(confint(m_lm))

b0 <- coef(m_lm)[1]
b1 <- coef(m_lm)[2]
cat(sprintf("Уравнение: price_hat = %.3f + %.3f * rooms\n", b0, b1))
cat(sprintf("Каждая дополнительная комната повышает цену в среднем на %.2f.\n", b1))

res <- resid(m_lm)

png(file.path(fig_dir, "lab7_diagnostics.png"), width = 1800, height = 800, res = 160)
par(mfrow = c(1, 2), mar = c(4.4, 4.4, 2.6, 1.2), cex.main = 0.95)

qqnorm(res, pch = 16, cex = 0.5, col = adjustcolor("steelblue", 0.55),
       main = "QQ-график остатков", xlab = "Теоретические квантили",
       ylab = "Выборочные квантили остатков")
qqline(res, col = "red", lwd = 2)

x_max <- quantile(train$price, 0.99)
y_max_res <- 130
y_min_res <- -70

plot(train$price, res, pch = 16, cex = 0.5, col = adjustcolor("steelblue", 0.55),
     xlim = c(0, x_max), ylim = c(y_min_res, y_max_res),
     main = "Остатки против фактической цены",
     xlab = "Фактическая цена", ylab = "Остатки")
abline(h = 0, lty = 2)

n_out <- sum(train$price > x_max | res > y_max_res | res < y_min_res)
if (n_out > 0) {
  mtext(paste0("Оси ограничены; вне границ: ", n_out, " набл."),
        side = 3, line = 0.2, cex = 0.75, col = "grey40")
}
invisible(dev.off())

metrics <- function(actual, predicted) {
  e <- actual - predicted
  c(MSE  = mean(e^2),
    RMSE = sqrt(mean(e^2)),
    MAPE = 100 * mean(abs(e) / actual))
}
m_lm_train <- metrics(train$price, fitted(m_lm))
m_lm_test  <- metrics(test$price, predict(m_lm, newdata = test))
print(round(rbind(Обучающая = m_lm_train, Тестовая = m_lm_test), 3))

taus <- c(0.1, 0.5, 0.9)
m_rq <- suppressWarnings(rq(price ~ rooms, tau = taus, data = train))
print(summary(m_rq))
print(round(coef(m_rq), 4))

for (i in seq_along(taus)) {
  cat(sprintf("  tau = %.1f: price = %.1f + %.1f * rooms\n",
              taus[i], coef(m_rq)[1, i], coef(m_rq)[2, i]))
}

rq_train <- predict(m_rq, newdata = train)
rq_test  <- predict(m_rq, newdata = test)

wmetrics <- function(actual, predicted, tau) {
  e <- actual - predicted
  w <- ifelse(e >= 0, tau, 1 - tau)
  w <- w / mean(w)
  c(wMAE  = mean(w * abs(e)),
    wMAPE = 100 * mean(w * abs(e) / actual))
}

rq_metrics <- data.frame()
for (i in seq_along(taus)) {
  tr_w <- wmetrics(train$price, rq_train[, i], taus[i])
  te_w <- wmetrics(test$price,  rq_test[, i],  taus[i])
  rq_metrics <- rbind(rq_metrics, data.frame(
    tau        = taus[i],
    wMAE_train = tr_w["wMAE"], wMAPE_train = tr_w["wMAPE"],
    wMAE_test  = te_w["wMAE"], wMAPE_test  = te_w["wMAPE"]
  ))
}
print(round(rq_metrics, 3), row.names = FALSE)

set.seed(2)
xj <- jitter(dat$rooms, amount = 0.16)
cols <- c("0.1" = "#1b9e77", "0.5" = "#d95f02", "0.9" = "#7570b3")

y_max_plot <- quantile(dat$price, 0.99)

png(file.path(fig_dir, "lab7_models.png"), width = 1800, height = 1300, res = 170)
par(mar = c(4.6, 4.6, 3.0, 1.2))
plot(xj, dat$price, pch = 16, cex = 0.55,
     col = adjustcolor("grey35", 0.30),
     xaxt = "n", xlim = c(0.6, 4.4), ylim = c(0, y_max_plot),
     xlab = "Число комнат", ylab = "Цена квартиры",
     main = "МНК- и квантильные линии регрессии (вариант 11)")
axis(1, at = 1:4)
grid(col = "grey90", lty = 1)

abline(m_lm, col = "black", lwd = 3, lty = 1)
for (i in seq_along(taus)) {
  abline(a = coef(m_rq)[1, i], b = coef(m_rq)[2, i],
         col = cols[i], lwd = 2.6, lty = c(2, 5, 4)[i])
}

legend("topleft", bty = "o", bg = adjustcolor("white", 0.85),
       box.col = NA, cex = 0.95,
       legend = c("МНК (среднее)",
                  expression("Квантильная регрессия, " * tau == 0.1),
                  expression("Квантильная регрессия, " * tau == 0.5),
                  expression("Квантильная регрессия, " * tau == 0.9)),
       col = c("black", cols), lwd = c(3, 2.6, 2.6, 2.6),
       lty = c(1, 2, 5, 4))

n_out_y <- sum(dat$price > y_max_plot)
if (n_out_y > 0) {
  mtext(paste0("Показаны цены до ", round(y_max_plot), "; ", n_out_y, " набл. выше не изображены"),
        side = 3, line = 0.2, cex = 0.75, col = "grey40")
}
invisible(dev.off())

cat("Рисунки сохранены в папке '", fig_dir, "':\n", sep = "")
print(list.files(fig_dir))