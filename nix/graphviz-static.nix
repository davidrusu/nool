# Graphviz as static libraries, for the DAG view's layout (src/backend/dag_layout.cpp): the
# core libraries plus the dot layout and core (attribute output) plugins, with no image,
# font, HTML-label (expat) or language-binding dependencies, so the backend dylib links
# only the system's libc++ and libSystem.
{ graphviz }:
graphviz.overrideAttrs (old: {
  pname = "graphviz-static-min";
  buildInputs = [ ];
  configureFlags = (old.configureFlags or [ ]) ++ [
    "--enable-static" "--disable-shared" "--disable-ltdl" "--without-expat" "--without-zlib"
    "--without-x" "--without-gdk" "--without-gdk-pixbuf" "--without-gtk" "--without-pangocairo"
    "--without-gd" "--without-gts" "--without-rsvg" "--without-poppler" "--without-webp"
    "--without-qt" "--without-libgd" "--without-freetype2" "--without-fontconfig"
    "--without-ghostscript" "--without-lasi" "--without-glade" "--without-devil"
    "--disable-swig" "--disable-sharp" "--disable-go" "--disable-java" "--disable-lua"
    "--disable-perl" "--disable-php" "--disable-python" "--disable-r" "--disable-ruby"
    "--disable-tcl" "--disable-guile" "--disable-ocaml" "--disable-d" "--disable-javascript"
  ];
  postFixup = "";
  postInstall = "";
  doCheck = false;
})
