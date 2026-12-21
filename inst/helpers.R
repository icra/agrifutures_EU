library(tidyverse)
use('janitor', 'clean_names')

crops <- tribble(
  ~code, ~crop,
  'blat', 'wheat',
  'class_211', 'soft_wheat',
  'class_212', 'hard_wheat',
  'class_213', 'barley',
  'class_216', 'corn',
  'class_232', 'rapeseed'
)