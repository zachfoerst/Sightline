BUNDLE := SightlineAuthPlugin.bundle
SOURCES := SightlineAuthPlugin.c

all: $(BUNDLE)

$(BUNDLE): $(SOURCES) Info.plist
	mkdir -p $(BUNDLE)/Contents/MacOS
	cp Info.plist $(BUNDLE)/Contents/Info.plist
	clang -bundle -fPIC -mmacosx-version-min=15.0 \
		-framework Security \
		-framework CoreFoundation \
		-o $(BUNDLE)/Contents/MacOS/SightlineAuthPlugin \
		$(SOURCES)

clean:
	rm -rf $(BUNDLE)

.PHONY: all clean
