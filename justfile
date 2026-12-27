default:
  just --list

# Regenerate the Rust wrappers, man/ and NAMESPACE.
document:
  Rscript -e 'devtools::document()'

test:
  Rscript -e 'devtools::test()'

check:
  Rscript -e 'devtools::check(args = "--as-cran")'

fmt:
  cargo fmt --manifest-path src/rust/Cargo.toml
  air format .

# Drive the examples in headless Chromium.
browser:
  node dev/browser.mjs

# Bundle the crates for a CRAN build.
vendor:
  Rscript -e 'rextendr::vendor_crates()'

# Build the website in _site. dev/site/build.R says what it needs.
site:
  Rscript dev/site/build.R

# Serve the website on port 8090, and build it again after each change.
watch:
  Rscript dev/site/watch.R
