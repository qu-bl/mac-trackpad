CXX ?= c++
BUILD ?= build
RIVE ?= ../rive-runtime
RIVE_LIB ?= $(BUILD)/librive.a
RIVE_OBJECTS := $(patsubst %.cpp,$(BUILD)/rive/%.o,$(shell cat packaging/rive.sources))
PACKAGES := gio-2.0 atspi-2 cairo-xlib x11 xtst openssl
SYSINCLUDES ?= $(shell pkg-config --cflags $(PACKAGES))
LIBS ?= $(shell pkg-config --libs $(PACKAGES)) -ldl -pthread
CXXFLAGS ?= -O2
FLAGS := -std=c++17 -fno-rtti -ffunction-sections -fdata-sections -DNDEBUG -DRELEASE -I$(RIVE)/include
APP := $(BUILD)/minimal-trackpad
TEST := $(BUILD)/check
.PHONY: all clean check test deb
all: $(APP) $(BUILD)/mirror-guard

$(BUILD)/mirror-guard: ../Mirror/guard.cpp
	@mkdir -p $(@D)
	$(CXX) -std=c++17 $(CXXFLAGS) $(CPPFLAGS) -Wall -Wextra $< $(LDFLAGS) -o $@

$(BUILD)/art.inc: art/TouchPad.riv
	@mkdir -p $(@D)
	@{ echo 'static const unsigned char kArt[] = {'; od -An -v -t u1 $< | awk '{for(i=1;i<=NF;i++)printf "%s,",$$i;print ""}'; echo '};'; } >$@.tmp
	@mv $@.tmp $@

$(BUILD)/rive/%.o: $(RIVE)/%.cpp
	@mkdir -p $(@D)
	$(CXX) $(FLAGS) $(CXXFLAGS) -fno-exceptions -D_RIVE_INTERNAL_ -I$(RIVE)/dependencies -include rive_yoga_renames.h -MMD -MP -c $< -o $@

$(BUILD)/librive.a: $(RIVE_OBJECTS)
	$(AR) rcs $@ $^

-include $(RIVE_OBJECTS:.o=.d)

$(APP): src/main.cpp
$(TEST): tests/test.cpp
$(APP) $(TEST): $(wildcard src/*.hpp) $(BUILD)/art.inc $(RIVE_LIB)
	$(CXX) $(FLAGS) $(CXXFLAGS) $(CPPFLAGS) $(SYSINCLUDES) -I$(BUILD) -Isrc -Wall -Wextra -Wno-unused-parameter $(filter %.cpp,$^) $(RIVE_LIB) $(LDFLAGS) -Wl,--gc-sections -Wl,--as-needed $(LIBS) -o $@

check test: $(TEST)
	$(RUN) $(TEST)
deb: all
	sh packaging/deb.sh $(APP) $(BUILD) $(ARCH)
clean:
	rm -rf $(BUILD)

