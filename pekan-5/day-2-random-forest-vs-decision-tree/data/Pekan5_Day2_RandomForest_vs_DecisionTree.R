# =====================================================================
# Hands On Pekan 5 · Day 2
# Random Forest vs Decision Tree untuk prediksi status klaim kendaraan
# BPJS Data Analytics Training · datAIsolv x BPJS Kesehatan
#
# Cara pakai:
#   1. Simpan file ini satu folder dengan data_claim.xlsx
#   2. Di RStudio: Session > Set Working Directory > To Source File Location
#   3. Jalankan bagian demi bagian (Ctrl + Enter)
#
# Paket yang dibutuhkan (sekali saja):
# install.packages(c("dplyr", "ggplot2", "readxl", "reshape2", "caret",
#                    "randomForest", "ROSE", "pROC", "rpart", "rpart.plot"))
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
library(rpart)         # decision tree
library(rpart.plot)    # visualisasi decision tree


## ---- load-data ----
# Pastikan working directory = folder tempat file ini & data_claim.xlsx
dataset <- read_excel("data_claim.xlsx", sheet = "Sheet1")
head(dataset, n = 5)


# =====================================================================
# 1. DATA UNDERSTANDING
# =====================================================================

## ---- rename ----
dataset <- dataset %>% rename(
  usia            = agarald,   # usia pemilik kendaraan
  gender          = kon,       # M = laki-laki, K = perempuan
  zona            = zon,       # zona geografis (1-7)
  kelas_kendaraan = mcklass,   # kelas kendaraan (1-7)
  usia_kendaraan  = fordald,   # usia kendaraan (tahun)
  kelas_bonus     = bonuskl,   # kelas bonus-malus
  tahun_polis     = duration,  # lama polis berjalan (tahun)
  jml_klaim       = antskad,   # jumlah klaim
  biaya_klaim     = skadkost   # total biaya klaim
)
str(dataset)


## ---- data-type ----
# Kode kategori (zona, kelas_kendaraan, kelas_bonus) diubah menjadi factor.
# Variabel yang memang angka (usia, usia_kendaraan, tahun_polis,
# jml_klaim, biaya_klaim) tetap numerik.
dataset <- dataset %>%
  mutate(
    across(c(zona, kelas_kendaraan, kelas_bonus, gender), as.factor)
  )

# Variabel target: status = Claim jika jml_klaim > 0
dataset <- dataset %>%
  mutate(
    status = factor(
      ifelse(jml_klaim > 0, 1, 0),
      levels = c(0, 1),
      labels = c("NoClaim", "Claim")
    )
  )

table(dataset$status)
prop.table(table(dataset$status))


# =====================================================================
# 2. DATA CLEANING
# =====================================================================

## ---- invalid ----
# Data tidak konsisten: tidak ada klaim, tapi biaya klaim > 0
invalid <- dataset %>% filter(status == "NoClaim", biaya_klaim > 0)
nrow(invalid)
head(invalid)

# Keluarkan baris tersebut
dataset <- dataset %>% filter(!(status == "NoClaim" & biaya_klaim > 0))
nrow(dataset)

# Kelas bonus seharusnya 1-7. Nilai di luar itu (mis. 70) adalah salah input.
table(dataset$kelas_bonus)
dataset <- dataset %>%
  filter(kelas_bonus %in% as.character(1:7)) %>%
  droplevels()        # buang level factor "70" yang sudah kosong
table(dataset$kelas_bonus)


## ---- missing ----
null_cols <- colSums(is.na(dataset))
null_cols[null_cols > 0]

# Semua baris dengan zona kosong berstatus NoClaim
dataset %>% filter(is.na(zona)) %>% count(status)


## ---- impute ----
# Imputasi modus: zona yang paling sering muncul pada kelompok NoClaim
mode_zona <- dataset %>%
  filter(status == "NoClaim", !is.na(zona)) %>%
  count(zona, sort = TRUE) %>%
  slice(1) %>%
  pull(zona)
mode_zona

dataset <- dataset %>%
  mutate(zona = if_else(is.na(zona), mode_zona, zona))

sum(is.na(dataset$zona))   # harus 0


## ---- outlier ----
# Fungsi bantu: batas bawah & atas metode IQR (Q1 - 1.5 IQR, Q3 + 1.5 IQR)
iqr_bounds <- function(x) {
  q1  <- quantile(x, 0.25, na.rm = TRUE)
  q3  <- quantile(x, 0.75, na.rm = TRUE)
  iqr <- q3 - q1
  c(lower = unname(q1 - 1.5 * iqr), upper = unname(q3 + 1.5 * iqr))
}

b_usia_kendaraan <- iqr_bounds(dataset$usia_kendaraan)
b_usia           <- iqr_bounds(dataset$usia)
b_tahun_polis    <- iqr_bounds(dataset$tahun_polis)
rbind(usia_kendaraan = b_usia_kendaraan,
      usia           = b_usia,
      tahun_polis    = b_tahun_polis)

# Tandai baris outlier (tidak dihapus, hanya diisolasi untuk dibandingkan)
dump_data <- dataset %>%
  filter(
    usia_kendaraan < b_usia_kendaraan["lower"] | usia_kendaraan > b_usia_kendaraan["upper"] |
    usia           < b_usia["lower"]           | usia           > b_usia["upper"] |
    tahun_polis    < b_tahun_polis["lower"]    | tahun_polis    > b_tahun_polis["upper"]
  )
nrow(dump_data)


## ---- outlier-compare ----
# Apakah proporsi klaim pada data outlier berbeda dengan data keseluruhan?
prop.table(table(dump_data$status))
prop.table(table(dataset$status))

ggplot(dataset, aes(y = usia)) +
  geom_boxplot(fill = "#8EC5FF") +
  labs(title = "Boxplot usia pemilik (semua data)")


# =====================================================================
# 3. EXPLORATORY DATA ANALYSIS
# =====================================================================

## ---- eda-usia ----
ggplot(dataset, aes(x = usia, fill = status)) +
  geom_density(alpha = 0.4) +
  labs(title = "Distribusi usia pemilik per status klaim")


## ---- eda-usia-kendaraan ----
ggplot(dataset, aes(x = usia_kendaraan, fill = status)) +
  geom_density(alpha = 0.4) +
  labs(title = "Distribusi usia kendaraan per status klaim")


## ---- eda-gender ----
ggplot(dataset, aes(x = gender, fill = status)) +
  geom_bar(position = "fill") +
  labs(y = "proporsi", title = "Proporsi klaim per gender")


## ---- eda-zona ----
dataset %>%
  filter(status == "Claim") %>%
  ggplot(aes(x = zona)) +
  geom_bar(fill = "#2F5BD3") +
  labs(title = "Jumlah polis yang klaim per zona")


## ---- eda-tahun-polis ----
dataset %>%
  filter(tahun_polis < 5) %>%
  ggplot(aes(x = tahun_polis, fill = status)) +
  geom_density(alpha = 0.4) +
  labs(title = "Distribusi lama polis (< 5 tahun) per status klaim")


## ---- eda-bonus ----
ggplot(dataset, aes(x = kelas_bonus, y = tahun_polis)) +
  geom_boxplot(fill = "#9EF0D2") +
  labs(title = "Lama polis per kelas bonus")


## ---- correlation ----
numeric_data <- dataset %>% select(where(is.numeric))
names(numeric_data)

correlation_matrix <- cor(numeric_data,
                          use = "pairwise.complete.obs",
                          method = "pearson")
cor_long <- melt(correlation_matrix)

ggplot(cor_long, aes(Var1, Var2, fill = value)) +
  geom_tile() +
  geom_text(aes(label = round(value, 2)), size = 3) +
  scale_fill_gradient2(low = "blue", mid = "white", high = "red",
                       midpoint = 0, limits = c(-1, 1)) +
  theme_minimal() +
  theme(axis.text.x = element_text(angle = 45, hjust = 1)) +
  labs(title = "Correlation Matrix", x = NULL, y = NULL, fill = "Korelasi")


# =====================================================================
# 4. PERSIAPAN MODELLING
# =====================================================================

## ---- split ----
# jml_klaim & biaya_klaim dikeluarkan: keduanya "membocorkan" jawaban
# (status dibuat dari jml_klaim), jadi tidak boleh menjadi prediktor.
model_data <- dataset %>% select(-jml_klaim, -biaya_klaim)

set.seed(71)
train_index <- createDataPartition(model_data$status, p = 0.80, list = FALSE)
train_data  <- model_data[train_index, ]
test_data   <- model_data[-train_index, ]

table(train_data$status)
table(test_data$status)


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
# 5. MODEL 1 · RANDOM FOREST STANDAR
# =====================================================================

## ---- rf-standard ----
set.seed(71)
rf_model_cl <- randomForest(status ~ ., data = train_data,
                            ntree = 500, mtry = 3, importance = TRUE)
rf_model_cl


## ---- rf-standard-oob ----
plot_oob(rf_model_cl, "OOB error · Random Forest standar")


## ---- rf-standard-eval ----
rf_prob_cl    <- predict(rf_model_cl, newdata = test_data, type = "prob")
rf_predict_cl <- predict(rf_model_cl, newdata = test_data, type = "class")

head(rf_prob_cl)

confusionMatrix(rf_predict_cl, test_data$status, positive = "Claim")


## ---- rf-standard-imp ----
varImpPlot(rf_model_cl, main = "Variable importance · RF standar")


# =====================================================================
# 6. MODEL 2 · RANDOM FOREST + UNDERSAMPLING (sampsize)
# =====================================================================

## ---- rf-weighted ----
# Setiap pohon mengambil 500 NoClaim dan 500 Claim (stratified),
# sehingga tiap pohon belajar dari data yang seimbang.
# Urutan angka mengikuti levels(train_data$status) = NoClaim, Claim
levels(train_data$status)

set.seed(71)
rf_model_weighted <- randomForest(status ~ ., data = train_data,
                                  ntree = 500,
                                  strata = train_data$status,
                                  sampsize = c(NoClaim = 500, Claim = 500),
                                  importance = TRUE)
rf_model_weighted


## ---- rf-weighted-oob ----
plot_oob(rf_model_weighted, "OOB error · RF undersampling")


## ---- rf-weighted-eval ----
rf_prob_weighted_cl       <- predict(rf_model_weighted, newdata = test_data, type = "prob")
rf_predict_weighted_class <- predict(rf_model_weighted, newdata = test_data, type = "class")

confusionMatrix(rf_predict_weighted_class, test_data$status, positive = "Claim")


## ---- rf-weighted-imp ----
varImpPlot(rf_model_weighted, main = "Variable importance · RF undersampling")


# =====================================================================
# 7. MODEL 3 · RANDOM FOREST + OVERSAMPLING (ROSE)
# =====================================================================

## ---- rose-data ----
# ROSE membuat data sintetis seimbang (p = 0.5) berukuran N baris.
# Catatan: ROSE bukan SMOTE, tapi tujuannya sama (menyeimbangkan kelas).
# Oversampling HANYA dilakukan pada data training.
set.seed(71)
rf_rose_data <- ROSE(status ~ ., data = train_data, N = 10000, p = 0.5)$data
table(rf_rose_data$status)


## ---- rf-rose ----
set.seed(71)
rf_model_rose <- randomForest(status ~ ., data = rf_rose_data,
                              ntree = 500, importance = TRUE)
rf_model_rose


## ---- rf-rose-oob ----
plot_oob(rf_model_rose, "OOB error · RF oversampling ROSE")


## ---- rf-rose-eval ----
rf_prob_rose    <- predict(rf_model_rose, newdata = test_data, type = "prob")
rf_predict_rose <- predict(rf_model_rose, newdata = test_data, type = "class")

confusionMatrix(rf_predict_rose, test_data$status, positive = "Claim")


## ---- rf-rose-imp ----
varImpPlot(rf_model_rose, main = "Variable importance · RF oversampling ROSE")


# =====================================================================
# 8. MODEL 4 & 5 · DECISION TREE (pembanding)
# =====================================================================

## ---- dt-baseline ----
dt_model <- rpart(status ~ ., data = train_data, method = "class",
                  control = rpart.control(cp = 0.001, minsplit = 20,
                                          minbucket = 10, maxdepth = 10))
dt_model


## ---- dt-baseline-eval ----
predictions_dt <- predict(dt_model, test_data, type = "class")
prob_dt        <- predict(dt_model, test_data, type = "prob")

confusionMatrix(predictions_dt, test_data$status, positive = "Claim")


## ---- dt-rose ----
set.seed(71)
dt_rose_data <- ROSE(status ~ ., data = train_data, N = 10000, p = 0.5)$data

dt_model_rose <- rpart(status ~ ., data = dt_rose_data, method = "class",
                       control = rpart.control(cp = 0.001, minsplit = 20,
                                               minbucket = 10, maxdepth = 10))


## ---- dt-rose-plot ----
# Pohon dipangkas (cp = 0.01) hanya untuk visualisasi agar mudah dibaca
rpart.plot(prune(dt_model_rose, cp = 0.01),
           type = 2, extra = 104, fallen.leaves = TRUE,
           box.palette = "GnBu", shadow.col = "gray", nn = TRUE)


## ---- dt-rose-eval ----
dt_predictions_rose <- predict(dt_model_rose, test_data, type = "class")
dt_prob_rose        <- predict(dt_model_rose, test_data, type = "prob")

confusionMatrix(dt_predictions_rose, test_data$status, positive = "Claim")


# =====================================================================
# 9. PERBANDINGAN ROC-AUC SEMUA MODEL
# =====================================================================

## ---- roc ----
make_roc <- function(prob) {
  roc(response = test_data$status, predictor = prob[, "Claim"],
      levels = c("NoClaim", "Claim"), direction = "<", quiet = TRUE)
}

roc_cl          <- make_roc(rf_prob_cl)
roc_weighted_cl <- make_roc(rf_prob_weighted_cl)
roc_rose_cl     <- make_roc(rf_prob_rose)
roc_dt          <- make_roc(prob_dt)
roc_rose_dt     <- make_roc(dt_prob_rose)

auc_tabel <- data.frame(
  Model = c("RF standar", "RF undersampling", "RF oversampling ROSE",
            "Decision Tree baseline", "Decision Tree ROSE"),
  AUC   = round(c(auc(roc_cl), auc(roc_weighted_cl), auc(roc_rose_cl),
                  auc(roc_dt), auc(roc_rose_dt)), 3)
)
auc_tabel


## ---- roc-plot ----
warna <- c("blue", "red", "darkgreen", "grey50", "orange")

plot(roc_cl, col = warna[1], lwd = 2,
     main = "ROC Curve: Random Forest vs Decision Tree")
plot(roc_weighted_cl, add = TRUE, col = warna[2], lwd = 2)
plot(roc_rose_cl,     add = TRUE, col = warna[3], lwd = 2)
plot(roc_dt,          add = TRUE, col = warna[4], lwd = 2, lty = 2)
plot(roc_rose_dt,     add = TRUE, col = warna[5], lwd = 2)

legend("bottomright",
       legend = paste0(auc_tabel$Model, " (AUC = ", auc_tabel$AUC, ")"),
       col = warna, lwd = 2, lty = c(1, 1, 1, 2, 1), cex = 0.8)


## ---- ringkasan ----
# Ringkasan sensitivity (recall Claim) & specificity tiap model
ringkas <- function(pred) {
  cm <- confusionMatrix(pred, test_data$status, positive = "Claim")
  round(c(cm$overall["Accuracy"], cm$byClass[c("Sensitivity", "Specificity",
                                               "Balanced Accuracy")]), 3)
}

perbandingan <- rbind(
  "RF standar"             = ringkas(rf_predict_cl),
  "RF undersampling"       = ringkas(rf_predict_weighted_class),
  "RF oversampling ROSE"   = ringkas(rf_predict_rose),
  "Decision Tree baseline" = ringkas(predictions_dt),
  "Decision Tree ROSE"     = ringkas(dt_predictions_rose)
)
cbind(perbandingan, AUC = auc_tabel$AUC)
