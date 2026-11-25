# =====================================================================
# Hands On Pekan 5 · Day 1
# Random Forest & penanganan data tidak seimbang · Studi kasus Caravan
# BPJS Data Analytics Training · datAIsolv x BPJS Kesehatan
#
# Cara pakai:
#   1. Simpan file ini satu folder dengan caravan_insurance.xlsx
#   2. Di RStudio: Session > Set Working Directory > To Source File Location
#   3. Jalankan bagian demi bagian (Ctrl + Enter)
#
# Paket yang dibutuhkan (sekali saja):
# install.packages(c("dplyr", "ggplot2", "readxl", "reshape2", "caret",
#                    "randomForest", "ROSE", "pROC"))
# =====================================================================


## ---- library ----
library(dplyr)
library(ggplot2)
library(readxl)
library(reshape2)      # melt() untuk correlation matrix
library(caret)         # createDataPartition(), confusionMatrix()
library(randomForest)  # randomForest()
library(ROSE)          # ROSE() untuk oversampling
library(pROC)          # roc(), auc()


## ---- load-data ----
data_caravan <- read_excel("caravan_insurance.xlsx", sheet = "Caravan")
dim(data_caravan)
head(data_caravan[, 1:8])


# =====================================================================
# 1. MEMAHAMI & MENYIAPKAN DATA
# =====================================================================

## ---- select ----
# Ambil 14 prediktor yang akan dianalisis + target Purchase
data_caravan <- data_caravan %>%
  select(MOSTYPE, MAANTHUI, MGEMOMV, MGEMLEEF, MOPLHOOG, MHKOOP, MHHUUR,
         MAUT1, MAUT2, MINKGEM, MKOOPKLA, PPERSAUT, PBRAND, APERSAUT,
         Purchase)


## ---- rename ----
data_caravan <- data_caravan %>% rename(
  subtype        = MOSTYPE,   # subtipe pelanggan (L0)
  n_houses       = MAANTHUI,  # jumlah rumah
  avg_house_size = MGEMOMV,   # rata-rata ukuran rumah tangga
  avg_age_cat    = MGEMLEEF,  # kategori rata-rata usia
  edu_level      = MOPLHOOG,  # proporsi pendidikan tinggi
  home_owner     = MHKOOP,    # proporsi pemilik rumah
  rented_house   = MHHUUR,    # proporsi rumah sewa
  one_car_house  = MAUT1,     # proporsi punya 1 mobil
  two_car_house  = MAUT2,     # proporsi punya 2 mobil
  avg_inc        = MINKGEM,   # rata-rata pendapatan
  purc_power     = MKOOPKLA,  # kelas daya beli
  contrb_car     = PPERSAUT,  # kontribusi polis mobil
  contrb_fire    = PBRAND,    # kontribusi polis kebakaran
  n_car_policy   = APERSAUT   # jumlah polis mobil
)

sapply(data_caravan, function(x) length(unique(x)))


## ---- data-type ----
# Pembagian tipe data:
#   factor  : avg_age_cat, edu_level, home_owner, rented_house, one_car_house,
#             two_car_house, avg_inc, purc_power, contrb_car, contrb_fire
#   numerik : subtype, n_houses, avg_house_size, n_car_policy
kolom_factor <- c("avg_age_cat", "edu_level", "home_owner", "rented_house",
                  "one_car_house", "two_car_house", "avg_inc", "purc_power",
                  "contrb_car", "contrb_fire")

data_caravan <- data_caravan %>%
  mutate(across(all_of(kolom_factor), as.factor),
         Purchase = factor(Purchase))

levels(data_caravan$Purchase)
str(data_caravan)


## ---- imbalance ----
table(data_caravan$Purchase)
prop.table(table(data_caravan$Purchase))

ggplot(data_caravan, aes(x = Purchase, fill = Purchase)) +
  geom_bar() +
  labs(title = "Distribusi target Purchase", y = "jumlah pelanggan")


## ---- correlation ----
# Untuk korelasi, semua variabel dikembalikan ke numerik sementara
temp <- data_caravan %>% mutate(across(where(is.factor), as.numeric))

corr_value <- cor(temp, method = "pearson", use = "pairwise.complete.obs")
corr_matrix_score <- melt(corr_value)

ggplot(corr_matrix_score, aes(Var1, Var2, fill = value)) +
  geom_tile() +
  geom_text(aes(label = round(value, 2)), size = 2.6) +
  scale_fill_gradient2(low = "red", mid = "white", high = "blue",
                       midpoint = 0, limits = c(-1, 1)) +
  theme_minimal() +
  theme(axis.text.x = element_text(angle = 45, hjust = 1)) +
  labs(title = "Correlation Matrix", x = NULL, y = NULL, fill = "Korelasi")


# =====================================================================
# 2. SPLIT TRAINING & TESTING
# =====================================================================

## ---- split ----
set.seed(71)
train_index <- createDataPartition(data_caravan$Purchase, p = 0.85, list = FALSE)
train_data  <- data_caravan[train_index, ]
test_data   <- data_caravan[-train_index, ]

table(train_data$Purchase)
table(test_data$Purchase)


## ---- helper-oob ----
# Fungsi bantu: plot OOB error per jumlah pohon untuk model randomForest
plot_oob <- function(model, judul) {
  err <- as.data.frame(model$err.rate)
  err$Trees <- seq_len(nrow(err))
  err_long <- reshape2::melt(err, id.vars = "Trees",
                             variable.name = "Type", value.name = "Error")
  ggplot(err_long, aes(x = Trees, y = Error, color = Type)) +
    geom_line() +
    labs(title = judul)
}


# =====================================================================
# 3. MODEL 1 · RANDOM FOREST BASELINE
# =====================================================================

## ---- rf-baseline ----
set.seed(71)
rf_baseline <- randomForest(Purchase ~ ., data = train_data,
                            ntree = 500, importance = TRUE)
rf_baseline


## ---- rf-baseline-oob ----
plot_oob(rf_baseline, "OOB error · RF baseline")


## ---- rf-baseline-eval ----
rf_baseline_predict <- predict(rf_baseline, newdata = test_data, type = "class")
rf_baseline_prob    <- predict(rf_baseline, newdata = test_data, type = "prob")

confusionMatrix(rf_baseline_predict, test_data$Purchase, positive = "Yes")


# =====================================================================
# 4. MODEL 2 · UNDERSAMPLING (sampsize)
# =====================================================================

## ---- rf-unders ----
# Tiap pohon hanya mengambil 500 "No" dan 250 "Yes".
# PENTING: urutan sampsize mengikuti levels(Purchase) = "No", "Yes".
levels(train_data$Purchase)

set.seed(71)
rf_unders <- randomForest(Purchase ~ ., data = train_data,
                          ntree = 500, importance = TRUE,
                          strata = train_data$Purchase,
                          sampsize = c(No = 500, Yes = 250))
rf_unders


## ---- rf-unders-oob ----
plot_oob(rf_unders, "OOB error · RF undersampling")


## ---- rf-unders-eval ----
rf_unders_predict <- predict(rf_unders, newdata = test_data, type = "class")
rf_unders_prob    <- predict(rf_unders, newdata = test_data, type = "prob")

confusionMatrix(rf_unders_predict, test_data$Purchase, positive = "Yes")


# =====================================================================
# 5. MODEL 3 · OVERSAMPLING (ROSE)
# =====================================================================

## ---- rose-data ----
# ROSE membuat data training sintetis yang seimbang (p = 0.5).
# Oversampling HANYA untuk data training; data testing tetap asli.
set.seed(71)
rf_overs_data <- ROSE(Purchase ~ ., data = train_data, N = 10000, p = 0.5)$data
table(rf_overs_data$Purchase)


## ---- rf-overs ----
set.seed(71)
rf_overs <- randomForest(Purchase ~ ., data = rf_overs_data,
                         ntree = 500, importance = TRUE)
rf_overs


## ---- rf-overs-oob ----
plot_oob(rf_overs, "OOB error · RF oversampling ROSE")


## ---- rf-overs-eval ----
rf_overs_predict <- predict(rf_overs, newdata = test_data, type = "class")
rf_overs_prob    <- predict(rf_overs, newdata = test_data, type = "prob")

confusionMatrix(rf_overs_predict, test_data$Purchase, positive = "Yes")


# =====================================================================
# 6. PERBANDINGAN MODEL
# =====================================================================

## ---- roc ----
make_roc <- function(prob) {
  roc(response = test_data$Purchase, predictor = prob[, "Yes"],
      levels = c("No", "Yes"), direction = "<", quiet = TRUE)
}

roc_baseline <- make_roc(rf_baseline_prob)
roc_unders   <- make_roc(rf_unders_prob)
roc_overs    <- make_roc(rf_overs_prob)


## ---- roc-plot ----
plot(roc_baseline, col = "blue", lwd = 2,
     main = "ROC Curve: Baseline vs Undersampling vs Oversampling")
plot(roc_unders, add = TRUE, col = "red",       lwd = 2)
plot(roc_overs,  add = TRUE, col = "darkgreen", lwd = 2)

legend("bottomright",
       legend = c(
         paste("RF baseline (AUC =",      round(auc(roc_baseline), 3), ")"),
         paste("RF undersampling (AUC =", round(auc(roc_unders),   3), ")"),
         paste("RF ROSE (AUC =",          round(auc(roc_overs),    3), ")")
       ),
       col = c("blue", "red", "darkgreen"), lwd = 2, cex = 0.85)


## ---- ringkasan ----
ringkas <- function(pred, roc_obj) {
  cm <- confusionMatrix(pred, test_data$Purchase, positive = "Yes")
  round(c(cm$overall["Accuracy"],
          cm$byClass[c("Sensitivity", "Specificity", "Balanced Accuracy")],
          AUC = as.numeric(auc(roc_obj))), 3)
}

rbind(
  "RF baseline"      = ringkas(rf_baseline_predict, roc_baseline),
  "RF undersampling" = ringkas(rf_unders_predict,   roc_unders),
  "RF ROSE"          = ringkas(rf_overs_predict,    roc_overs)
)


## ---- importance ----
# Variabel paling berpengaruh menurut model undersampling
varImpPlot(rf_unders, main = "Variable importance · RF undersampling")
