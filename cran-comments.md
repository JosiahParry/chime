## Before submission

* doorbell must be on CRAN first. Then remove `Remotes` from DESCRIPTION.
* Publish the repository and the website, so that the URLs in DESCRIPTION work.
* Run `just vendor`, so that the build does not download crates.

## R CMD check results

0 errors | 3 warnings | 0 notes with R 4.6.1 on macOS. The steps above resolve
the first two.

* CRAN incoming feasibility: doorbell is not on CRAN, and the URLs do not exist
  yet.
* Rust compilation: the build downloads crates.
* Top-level files: the machine does not have the `checkbashisms` script.
