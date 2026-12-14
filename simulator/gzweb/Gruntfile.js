// Concatenates the gz3d sources and their bundled dependencies into
// gz3d/build/gz3d.gui.js, the single script the web client loads.
module.exports = function(grunt) {
  grunt.initConfig({
    concat: {
      build_gui: {
        src: ['gz3d/client/js/include/three.js',
              'gz3d/client/js/include/three.compat.js',
              'gz3d/client/js/include/*.js',
              '!gz3d/client/js/include/stats.min.js',
              'gz3d/src/gz*.js'],
        dest: 'gz3d/build/gz3d.gui.js'
      }
    }
  });
  grunt.loadNpmTasks('grunt-contrib-concat');
};
